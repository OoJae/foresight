// Generates src/brain/ForesightBrain.sol (and src/brain/BrainSeed.sol) from a reservoir seed.
//
//   npx tsx gen/brain.ts                       # the v1.2 seed (D11): keccak256("foresight/research/provisional-seed-v1")
//   npx tsx gen/brain.ts --seed 0x<64 hex>     # any other seed (the old dev seed is keccak256("foresight-dev-seed"))
//   npx tsx gen/brain.ts --check               # regenerate in memory and fail if the committed files differ (CI)
//   npx tsx gen/brain.ts --out-dir <dir>       # write elsewhere (default: src/brain next to this repo's gen/)
//
// ForesightBrain is the deployed twin of ReferenceBrain: the same public functions, the same bits, but straight-line
// Yul. The reservoir's columns, signs and biases are read from the seed here (twin/brain.ts `deriveReservoir`, which
// ReferenceBrain re-derives independently on-chain) and written into the bytecode as immediates; the readout and the
// NLMS update are unrolled lane by lane over the packed words; log2 uses a de Bruijn lookup (the target is cancun, so
// there is no CLZ). The output is a pure function of the seed: same seed, same bytes.
import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import type { Hex } from "viem";

import {
  BIAS_Q14,
  DEV_SEED,
  FREE_MIN_WAD,
  RESEARCH_SEED,
  LOG2_WAD_Q24,
  N,
  ONE_Q14,
  W_IN_Q14,
  W_REC_Q14,
  WAD,
  deriveReservoir,
  type Reservoir,
  type ReservoirRow,
} from "../twin/brain.ts";

export const DEBRUIJN32 = 0x077cb531n;

/** table[((DEBRUIJN32 << n) mod 2^32) >> 27] = n, for n in 0..31, as one 32-byte word (byte 0 = most significant). */
export function deBruijnTable(): bigint[] {
  const table = new Array<bigint>(32).fill(-1n);
  for (let n = 0n; n < 32n; n++) {
    const idx = Number(((DEBRUIJN32 << n) & 0xffffffffn) >> 27n);
    if (table[idx] !== -1n) throw new Error("not a de Bruijn sequence");
    table[idx] = n;
  }
  return table;
}

const hex = (v: bigint): string => `0x${v.toString(16)}`;
const hexWord = (bytes: bigint[]): string => `0x${bytes.map((b) => b.toString(16).padStart(2, "0")).join("")}`;

// ---- Yul expression helpers ------------------------------------------------------------------------------------------

const read16 = (word: string, i: number): string =>
  i === 0 ? `signextend(1, ${word})` : i === 15 ? `sar(240, ${word})` : `sar(240, shl(${240 - 16 * i}, ${word}))`;
const read32 = (word: string, i: number): string =>
  i === 0 ? `signextend(3, ${word})` : `signextend(3, shr(${32 * i}, ${word}))`;
const xRead = (c: number): string => read16(c < 16 ? "x0" : "x1", c & 15);

/** A Yul expression for the signed sum of `terms` (positive ones first; at least one term). */
function signedSum(terms: { expr: string; neg: boolean }[]): string {
  const add = (xs: string[]): string => xs.reduce((acc, t) => `add(${acc}, ${t})`);
  const pos = terms.filter((t) => !t.neg).map((t) => t.expr);
  const neg = terms.filter((t) => t.neg).map((t) => t.expr);
  if (pos.length === 0) return `sub(0, ${add(neg)})`;
  return neg.reduce((acc, t) => `sub(${acc}, ${t})`, add(pos));
}

const sgnName = (neg: boolean): string => (neg ? "-" : "+");
export function describeRow(row: ReservoirRow): string {
  const w = row.cols.map((c, k) => `${sgnName(row.neg[k]!)}x${c}`).join(" ");
  const i = row.ins.map((d, j) => `${sgnName(row.inNeg[j]!)}e${d}`).join(" ");
  const b = row.bias === 0 ? "" : row.bias > 0 ? " + 0.1" : " - 0.1";
  return `0.225 (${w}) + 0.5 (${i})${b}`;
}

/**
 * The no-inline barrier: a statement that does nothing (`leave` returns `v` exactly as it already is) but stops the Yul
 * optimizer from inlining the function it ends: the FullInliner never inlines a function that contains `leave`, and a
 * conditional `leave` is not removed as redundant. Without it, solc inlines every helper into one body, shares lane
 * reads across it, runs out of stack and re-materializes or spills values: 179 KB instead of ~10 KB.
 */
const NOINLINE = (v: string): string => `if iszero(${v}) { leave } // NO-INLINE barrier (a no-op)`;

/** Rounds `v` (a Yul identifier) right by `bits` half to even, in place. */
function roundShift(v: string, bits: number, ind: string): string[] {
  const half = hex(1n << BigInt(bits - 1));
  const mask = hex((1n << BigInt(bits)) - 1n);
  return [
    `${ind}let rem := and(${v}, ${mask})`,
    `${ind}${v} := sar(${bits}, ${v})`,
    `${ind}${v} := add(${v}, or(gt(rem, ${half}), and(eq(rem, ${half}), and(${v}, 1))))`,
  ];
}

// ---- step ------------------------------------------------------------------------------------------------------------

/** The lane reads (state lanes, own lane, event lanes) a unit needs; units grouped in one function share them. */
function unitReads(row: ReservoirRow, r: number): Set<string> {
  return new Set([...row.cols.map((c) => `x${c}`), `x${r}`, ...row.ins.map((d) => `e${d}`)]);
}

/**
 * Splits each half of the units (0..15 and 16..31, whose results land in the same state word) into groups of 4 that
 * share as many lane reads as possible: start from 0-3, 4-7, ... and swap units between groups while that lowers the
 * total number of distinct reads. Deterministic: a fixed scan order and strict improvements only.
 */
export function unitGroups(res: Reservoir, size = 4): number[][] {
  const cost = (g: number[]): number => {
    const u = new Set<string>();
    for (const r of g) for (const k of unitReads(res.rows[r]!, r)) u.add(k);
    return u.size;
  };
  const groups: number[][] = [];
  for (const half of [0, 16]) {
    const gs: number[][] = [];
    for (let g = 0; g < 16 / size; g++) gs.push(Array.from({ length: size }, (_, k) => half + g * size + k));
    for (let improved = true; improved; ) {
      improved = false;
      for (let a = 0; a < gs.length; a++)
        for (let b = a + 1; b < gs.length; b++)
          for (let i = 0; i < size; i++)
            for (let j = 0; j < size; j++) {
              const ga = [...gs[a]!];
              const gb = [...gs[b]!];
              [ga[i], gb[j]] = [gb[j]!, ga[i]!];
              if (cost(ga) + cost(gb) < cost(gs[a]!) + cost(gs[b]!)) {
                gs[a] = ga;
                gs[b] = gb;
                improved = true;
              }
            }
    }
    groups.push(...gs.map((g) => [...g].sort((x, y) => x - y)));
  }
  return groups;
}

/** p_r in Q28 as a Yul expression: 3686 (signed sum of 4 state lanes) + 2^15 (signed sum of 2 event lanes) + bias. */
function preActivation(row: ReservoirRow): string {
  const add = (xs: string[]): string => xs.reduce((acc, t) => `add(${acc}, ${t})`);
  const diff = (pos: string[], neg: string[]): string => neg.reduce((acc, t) => `sub(${acc}, ${t})`, add(pos));
  const xp = row.cols.filter((_, k) => !row.neg[k]).map(xRead);
  const xn = row.cols.filter((_, k) => row.neg[k]).map(xRead);
  const ep = row.ins.filter((_, j) => !row.inNeg[j]).map((d) => read16("ev", d));
  const en = row.ins.filter((_, j) => row.inNeg[j]).map((d) => read16("ev", d));
  // each part is a magnitude with a sign, so an all-negative sum costs no negation
  const parts: { expr: string; neg: boolean }[] = [
    xp.length ? { expr: `mul(${W_REC_Q14}, ${xn.length ? diff(xp, xn) : add(xp)})`, neg: false }
      : { expr: `mul(${W_REC_Q14}, ${add(xn)})`, neg: true },
    ep.length ? { expr: `shl(15, ${en.length ? diff(ep, en) : add(ep)})`, neg: false }
      : { expr: `shl(15, ${add(en)})`, neg: true },
  ];
  if (row.bias !== 0) parts.push({ expr: String(BIAS_Q14 * ONE_Q14), neg: row.bias < 0 });
  const pos = parts.filter((t) => !t.neg).map((t) => t.expr);
  const neg = parts.filter((t) => t.neg).map((t) => t.expr);
  return pos.length ? diff(pos, neg) : `sub(0, ${add(neg)})`;
}

function emitStep(res: Reservoir): string[] {
  const I = "            ";
  const J = I + "    ";
  const C27 = hex(27n << 56n);
  const groups = unitGroups(res);
  const L: string[] = [];
  L.push(`        assembly ("memory-safe") {`);
  L.push(`${I}// Unit r: p = W.x + W_in.e + b in Q28, clamped to [-3, 3]; t = 27 + p^2 and u = 27 + 9 p^2 (Q56), so`);
  L.push(`${I}// rtanh(p) = p t / (2^28 u) exactly, and the new lane is x + round((p t - 2^14 x u) / d), d = 2^(s+14) u.`);
  L.push(`${I}// It is computed as floor(tt / d) with tt = p t + u (cs - 2^14 x) and cs = 2^(s+13) (1 + 2^18): the 2^(s+13) u`);
  L.push(`${I}// term adds d / 2 (round half up), the 2^(s+31) u term adds 2^17 d so that tt > 0 (the 2^17 vanishes in the`);
  L.push(`${I}// 16-bit lane); on an exact tie (tt mod d = 0) an odd result moves down to even. Units are grouped four to a`);
  L.push(`${I}// function, chosen so that they share lane reads; each function returns its units' lanes, already in place.`);
  groups.forEach((rows, g) => {
    L.push(`${I}function units${g}(x0, x1, ev, cs, s14) -> v {`);
    rows.forEach((r, k) => {
      const row = res.rows[r]!;
      L.push(`${J}// unit ${r}: p = ${describeRow(row)}`);
      L.push(`${J}{`);
      const K = J + "    ";
      L.push(`${K}let p := ${preActivation(row)}`);
      L.push(`${K}if gt(add(p, 0x30000000), 0x60000000) {`);
      if (k === 0) L.push(`${K}    if iszero(p) { leave } // never taken (|p| > 3 here): NO-INLINE barrier`);
      L.push(`${K}    p := sub(0x30000000, mul(slt(p, 0), 0x60000000))`);
      L.push(`${K}}`);
      L.push(`${K}let p2 := mul(p, p)`);
      L.push(`${K}let t := add(${C27}, p2)`);
      L.push(`${K}let u := add(t, shl(3, p2))`);
      L.push(`${K}let xr := ${xRead(r)}`);
      L.push(`${K}let tt := add(mul(p, t), mul(u, sub(cs, shl(14, xr))))`);
      L.push(`${K}let d := shl(s14, u)`);
      L.push(`${K}let q := div(tt, d)`);
      L.push(`${K}if iszero(mod(tt, d)) { q := and(q, not(1)) }`);
      const lane = `and(add(xr, q), 0xffff)`;
      const placed = (r & 15) === 0 ? lane : `shl(${16 * (r & 15)}, ${lane})`;
      L.push(`${K}v := ${k === 0 ? placed : `or(v, ${placed})`}`);
      L.push(`${J}}`);
    });
    L.push(`${I}}`);
  });
  L.push(`${I}let x0 := mload(x)`);
  L.push(`${I}let x1 := mload(add(x, 0x20))`);
  L.push(`${I}// forge-lint: disable-next-line(incorrect-shift) shl(shift, value): 0x40001 shifted by s + 13`);
  L.push(`${I}let cs := shl(add(leakShift, 13), 0x40001)`);
  L.push(`${I}let s14 := add(leakShift, 14)`);
  for (let word = 0; word < 2; word++) {
    const calls = groups.flatMap((rows, g) => ((rows[0]! >> 4) === word ? [`units${g}(x0, x1, e, cs, s14)`] : []));
    L.push(`${I}mstore(${word === 0 ? "next" : "add(next, 0x20)"}, or(or(${calls[0]}, ${calls[1]}), or(${calls[2]}, ${calls[3]})))`);
  }
  L.push(`        }`);
  return L;
}

// ---- readout -----------------------------------------------------------------------------------------------------------

function emitPredict(): string[] {
  const I = "            ";
  const L: string[] = [`        assembly ("memory-safe") {`];
  L.push(`${I}let x0 := mload(x)`);
  L.push(`${I}let x1 := mload(add(x, 0x20))`);
  L.push(`${I}let acc := 0 // sum of w_i x_i, Q24 * Q14 = Q38`);
  L.push(`${I}let accF := 0 // sum of w_j f_j, Q24 * Q12 = Q36`);
  L.push(`${I}let wk := 0`);
  for (let word = 0; word < 6; word++) {
    L.push(`${I}wk := mload(${word === 0 ? "w" : `add(w, ${hex(BigInt(32 * word))})`})`);
    for (let k = 0; k < 8; k++) {
      const i = word * 8 + k;
      if (i < N) L.push(`${I}acc := add(acc, mul(${read32("wk", k)}, ${xRead(i)})) // lane ${i}: x${i}`);
      else if (i < N + 10)
        L.push(`${I}accF := add(accF, mul(${read32("wk", k)}, ${read16("f", i - N)})) // lane ${i}: f${i - N}`);
    }
  }
  L.push(`${I}// lane 42: the bias, times 1 = 2^14; the f part moves Q36 -> Q38`);
  L.push(`${I}acc := add(add(acc, shl(2, accF)), shl(14, ${read32("wk", 2)}))`);
  L.push(...roundShift("acc", 14, I));
  L.push(`${I}qQ24 := acc`);
  L.push(`        }`);
  return L;
}

function emitPredictLin(): string[] {
  const I = "            ";
  const L: string[] = [`        assembly ("memory-safe") {`];
  L.push(`${I}let acc := 0 // sum of v_j f_j, Q24 * Q12 = Q36`);
  L.push(`${I}let wk := mload(v)`);
  for (let j = 0; j < 8; j++) L.push(`${I}acc := add(acc, mul(${read32("wk", j)}, ${read16("f", j)})) // lane ${j}: f${j}`);
  L.push(`${I}wk := mload(add(v, 0x20))`);
  for (let j = 8; j < 10; j++)
    L.push(`${I}acc := add(acc, mul(${read32("wk", j - 8)}, ${read16("f", j)})) // lane ${j}: f${j}`);
  L.push(`${I}// lane 10: the bias; everything moves to Q38 (z in Q14)`);
  L.push(`${I}acc := add(shl(2, acc), shl(14, ${read32("wk", 2)}))`);
  L.push(...roundShift("acc", 14, I));
  L.push(`${I}qQ24 := acc`);
  L.push(`        }`);
  return L;
}

// ---- NLMS ------------------------------------------------------------------------------------------------------------

/**
 * The NLMS lane helper, defined once per assembly block: returns the int32 lane bits of clip(w + round(k z / den), +-8),
 * where round is half to even. k z is signed, den > 0: divide the magnitude, round, restore the sign.
 */
function nlmsLaneFn(I: string): string[] {
  const J = I + "    ";
  return [
    `${I}// lane(w, z) = clip(w + round(k z / den), +-8), as 32-bit lane bits`,
    `${I}function lane(wv, z, k, den) -> nv {`,
    `${J}let n := mul(k, z)`,
    `${J}let sg := sar(255, n)`,
    `${J}n := sub(xor(n, sg), sg)`,
    `${J}let dq := div(n, den)`,
    `${J}let r2 := shl(1, mod(n, den))`,
    `${J}dq := add(dq, or(gt(r2, den), and(eq(r2, den), and(dq, 1))))`,
    `${J}nv := add(wv, sub(xor(dq, sg), sg))`,
    `${J}nv := xor(nv, mul(xor(nv, 0x8000000), sgt(nv, 0x8000000)))`,
    `${J}nv := xor(nv, mul(xor(nv, not(0x7ffffff)), slt(nv, not(0x7ffffff))))`,
    `${J}nv := and(nv, 0xffffffff)`,
    `${J}${NOINLINE("nv")}`,
    `${I}}`,
  ];
}

/** One lane of the NLMS update: o |= lane(w_lane, z) shifted into lane `lane` of the current word. */
function nlmsLane(z: string, lane: number, comment: string, I: string): string[] {
  const call = `lane(${read32("wk", lane)}, ${z}, k, den)`;
  return [`${I}o := or(o, ${lane === 0 ? call : `shl(${32 * lane}, ${call})`}) // lane ${comment}`];
}

/**
 * Shared prologue: den = 10 (eps + |z|^2) in Q28, and k = eta g 2^14. The norm is a separate, non-inlined Yul function
 * so that its lane reads are not shared with the update pass.
 */
function nlmsPrologue(zs: string[], params: string, args: string, I: string): string[] {
  const J = I + "    ";
  const L: string[] = [];
  L.push(`${I}// eps + |z|^2 in Q28, every z_i in Q14: 2^24 (eps) + 2^28 (the constant 1) + the sum of the other z_i^2`);
  L.push(`${I}function normQ28(${params}) -> s {`);
  L.push(`${J}s := 0x11000000`);
  L.push(`${J}let t := 0`);
  for (const z of zs) L.push(`${J}t := ${z}`, `${J}s := add(s, mul(t, t))`);
  L.push(`${J}${NOINLINE("s")}`);
  L.push(`${I}}`);
  L.push(...nlmsLaneFn(I));
  if (args.includes("x0")) L.push(`${I}let x0 := mload(x)`, `${I}let x1 := mload(add(x, 0x20))`);
  L.push(`${I}let den := mul(10, normQ28(${args}))`);
  L.push(`${I}// k = eta g 2^14 with g = 10 (0.9 - 1{y < q}): 9, or -1 when y < q`);
  L.push(`${I}let k := shl(14, mul(eta, sub(9, mul(10, slt(yQ24, qQ24)))))`);
  return L;
}

function emitUpdate(): string[] {
  const I = "            ";
  const L: string[] = [`        assembly ("memory-safe") {`];
  const zs: string[] = [];
  for (let i = 0; i < N; i++) zs.push(xRead(i));
  for (let j = 0; j < 10; j++) zs.push(`shl(2, ${read16("fw", j)})`);
  L.push(...nlmsPrologue(zs, "x0, x1, fw", "x0, x1, f", I));
  L.push(`${I}let wk := 0`);
  L.push(`${I}let o := 0`);
  for (let word = 0; word < 6; word++) {
    L.push(`${I}wk := mload(${word === 0 ? "w" : `add(w, ${hex(BigInt(32 * word))})`})`);
    L.push(`${I}o := 0`);
    for (let k = 0; k < 8; k++) {
      const i = word * 8 + k;
      if (i < N) L.push(...nlmsLane(xRead(i), k, `${i}: x${i}`, I));
      else if (i < N + 10) L.push(...nlmsLane(`shl(2, ${read16("f", i - N)})`, k, `${i}: f${i - N}`, I));
      else if (i === N + 10) L.push(...nlmsLane("0x4000", k, `42: the bias (z = 1 = 2^14)`, I));
    }
    if (word < 5) {
      L.push(`${I}mstore(${word === 0 ? "next" : `add(next, ${hex(BigInt(32 * word))})`}, o)`);
    } else {
      L.push(`${I}// keep lanes 43..47 bit for bit, and lane 42 too when the bias is frozen`);
      L.push(`${I}let keep := shl(sub(96, shl(5, shr(255, etaQ24))), not(0))`);
      L.push(`${I}mstore(add(next, 0xa0), or(and(o, not(keep)), and(wk, keep)))`);
    }
  }
  L.push(`        }`);
  return L;
}

function emitUpdateLin(): string[] {
  const I = "            ";
  const L: string[] = [`        assembly ("memory-safe") {`];
  const zs: string[] = [];
  for (let j = 0; j < 10; j++) zs.push(`shl(2, ${read16("fw", j)})`);
  L.push(...nlmsPrologue(zs, "fw", "f", I));
  L.push(`${I}let wk := mload(v)`);
  L.push(`${I}let o := 0`);
  for (let j = 0; j < 8; j++) L.push(...nlmsLane(`shl(2, ${read16("f", j)})`, j, `${j}: f${j}`, I));
  L.push(`${I}mstore(next, o)`);
  L.push(`${I}wk := mload(add(v, 0x20))`);
  L.push(`${I}o := 0`);
  for (let j = 8; j < 10; j++) L.push(...nlmsLane(`shl(2, ${read16("f", j)})`, j - 8, `${j}: f${j}`, I));
  L.push(...nlmsLane("0x4000", 2, `10: the bias (z = 1 = 2^14)`, I));
  L.push(`${I}// keep lanes 11..15 bit for bit, and lane 10 too when the bias is frozen`);
  L.push(`${I}let keep := shl(sub(96, shl(5, shr(255, etaQ24))), not(0))`);
  L.push(`${I}mstore(add(next, 0x20), or(and(o, not(keep)), and(wk, keep)))`);
  L.push(`        }`);
  return L;
}

// ---- level features ----------------------------------------------------------------------------------------------------

function emitLevelFeatures(): string[] {
  const I = "            ";
  const table = hexWord(deBruijnTable());
  const L: string[] = [`        assembly ("memory-safe") {`];
  L.push(`${I}let u := uWad`);
  L.push(`${I}if gt(u, ${hex(WAD)}) { u := ${hex(WAD)} }`);
  L.push(`${I}// f1 = round(u 2^14 / 1e18) - 8192, half to even`);
  L.push(`${I}let num := shl(14, u)`);
  L.push(`${I}f1Q12 := div(num, ${hex(WAD)})`);
  L.push(`${I}let r2 := shl(1, mod(num, ${hex(WAD)}))`);
  L.push(`${I}f1Q12 := add(f1Q12, or(gt(r2, ${hex(WAD)}), and(eq(r2, ${hex(WAD)}), and(f1Q12, 1))))`);
  L.push(`${I}f1Q12 := sub(f1Q12, 8192)`);
  L.push(`${I}// m = max(1e18 - u, 2^-16 * 1e18), in [2^43, 2^60)`);
  L.push(`${I}let m := sub(${hex(WAD)}, u)`);
  L.push(`${I}if lt(m, ${hex(FREE_MIN_WAD)}) { m := ${hex(FREE_MIN_WAD)} }`);
  L.push(`${I}// n = msb(m): binary search down to 32 bits, then a 32-bit de Bruijn lookup`);
  L.push(`${I}let n := shl(7, gt(m, 0xffffffffffffffffffffffffffffffff))`);
  L.push(`${I}let t := shr(n, m)`);
  L.push(`${I}let b := shl(6, gt(t, 0xffffffffffffffff))`);
  L.push(`${I}n := or(n, b)`);
  L.push(`${I}t := shr(b, t)`);
  L.push(`${I}b := shl(5, gt(t, 0xffffffff))`);
  L.push(`${I}n := or(n, b)`);
  L.push(`${I}t := shr(b, t)`);
  L.push(`${I}t := or(t, shr(1, t))`);
  L.push(`${I}t := or(t, shr(2, t))`);
  L.push(`${I}t := or(t, shr(4, t))`);
  L.push(`${I}t := or(t, shr(8, t))`);
  L.push(`${I}t := or(t, shr(16, t))`);
  L.push(`${I}t := xor(t, shr(1, t)) // the top set bit alone: 2^(msb - n)`);
  L.push(`${I}n := or(n, byte(shr(27, and(mul(t, ${hex(DEBRUIJN32)}), 0xffffffff)), ${table}))`);
  L.push(`${I}// mantissa in [1, 2) as Q127, then 24 squarings, one fraction bit each`);
  L.push(`${I}m := shl(sub(127, n), m)`);
  L.push(`${I}let fr := 0`);
  for (let i = 23; i >= 0; i--) {
    L.push(`${I}m := shr(127, mul(m, m))`);
    L.push(`${I}b := shr(128, m)`);
    L.push(`${I}fr := or(fr, ${i === 0 ? "b" : `shl(${i}, b)`})`);
    L.push(`${I}m := shr(b, m)`);
  }
  L.push(`${I}// -log2(1 - u) in Q24 = log2Q24(1e18) - log2Q24(m); f2 = half of it in Q12 = it >> 13, half to even`);
  L.push(`${I}f2Q12 := sub(${hex(LOG2_WAD_Q24)}, or(shl(24, n), fr))`);
  L.push(...roundShift("f2Q12", 13, I));
  L.push(`${I}if gt(f2Q12, 32767) { f2Q12 := 32767 }`);
  L.push(`        }`);
  return L;
}

// ---- files -------------------------------------------------------------------------------------------------------------

export function normalizeSeed(seed: string): Hex {
  if (!/^0x[0-9a-fA-F]{64}$/.test(seed)) throw new Error(`seed must be 0x followed by 64 hex digits, got ${seed}`);
  return seed.toLowerCase() as Hex;
}

const header = (seed: Hex): string => `// GENERATED by gen/brain.ts --seed ${seed} — DO NOT EDIT`;

export function generateSeedFile(seed: Hex): string {
  const origin =
    seed === RESEARCH_SEED
      ? `/// This is research's fixed provisional seed, keccak256("foresight/research/provisional-seed-v1") (spec-v1.2 D11):
/// the reservoir the S0.1c/S0.1d twin results were computed with is the one deployed.`
      : seed === DEV_SEED
        ? `/// This is the old development seed, keccak256("foresight-dev-seed"); v1.2 deploys the D11 research seed.`
        : `/// A seed other than the D11 research seed: not the configuration the v1.2 results were computed with.`;
  return `${header(seed)}
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

/// @dev The seed both ReferenceBrain and ForesightBrain derive the reservoir from (see ReferenceBrain's NatSpec).
${origin}
bytes32 constant BRAIN_SEED = ${seed};
`;
}

export function generateBrain(seed: Hex): string {
  const res = deriveReservoir(seed);
  const rowDocs = res.rows.map((row, r) => `///   row ${String(r).padStart(2)}: ${describeRow(row)}`);
  const out: string[] = [];
  out.push(
    header(seed),
    `// SPDX-License-Identifier: MIT`,
    `pragma solidity ^0.8.29;`,
    ``,
    `// forgefmt: disable-start`,
    ``,
    `/// @title ForesightBrain`,
    `/// @notice The deployed brain: the same public functions as ReferenceBrain (docs/brain-api.md), returning the same`,
    `/// bits for every input, written as straight-line Yul. Linked by ForesightReactive and called with DELEGATECALL.`,
    `/// @dev Generated from seed ${seed}.`,
    `/// Do not edit: change ReferenceBrain, twin/brain.ts and gen/brain.ts together, then run`,
    `/// \`npx tsx gen/brain.ts --seed <seed>\`. test/brain/Differential.t.sol proves equality with ReferenceBrain.`,
    `/// - step: the reservoir below is baked in as immediates. Every recurrent weight is +-0.225 = 3686 in Q14, so a`,
    `///   row's W.x is one multiplication of a signed sum of four state lanes; W_in.e (+-0.5 * Q12, to Q28) is a shift`,
    `///   by 15 of a signed sum of two event lanes; the bias (+-0.1) is +-${BIAS_Q14 * ONE_Q14} in Q28. A lane is read as`,
    `///   sar(240, shl(240 - 16 i, word)), two 3-gas shifts.`,
    `/// - predict / update / predictLin / updateLin: unrolled over the 8 int32 lanes of each weight word.`,
    `/// - levelFeatures: msb by binary search plus a 32-bit de Bruijn table (no CLZ on cancun), then 24 squarings.`,
    `/// NO-INLINE: each Yul helper (four reservoir units, the z norm, the NLMS lane) contains a \`leave\` that changes`,
    `/// nothing (it is never taken, or returns the value as it already is). solc never inlines a function containing`,
    `/// \`leave\`; inlined into one body, the helpers share lane reads, run out of stack and get re-materialized or spilled`,
    `/// to memory (179 KB of code instead of ~12 KB).`,
    `/// Reservoir rows (p_r = pre-activation of unit r; W_in weight ${W_IN_Q14}/2^14 = 0.5):`,
    ...rowDocs,
    `library ForesightBrain {`,
    `    /// @notice \`leakShift\` must be 1 (leak 1/2) or 2 (leak 1/4).`,
    `    error InvalidLeakShift(uint256 leakShift);`,
    `    /// @notice The learning rate (\`etaQ24\` without bit 255) must be at most 1.0 = 2^24. Carries the raw argument.`,
    `    error EtaTooLarge(uint256 etaQ24);`,
    ``,
    `    /// @dev Bit 255 of \`etaQ24\`: leave the head bias (last lane) untouched.`,
    `    uint256 internal constant FREEZE_BIAS = 1 << 255;`,
    `    /// @dev 1.0 in Q24: the largest accepted learning rate.`,
    `    uint256 internal constant ETA_MAX = 1 << 24;`,
    ``,
    `    /// @notice The seed the reservoir was generated from.`,
    `    function seed() public pure returns (bytes32) {`,
    `        return ${seed};`,
    `    }`,
    ``,
    `    /// @notice x <- x + ((rtanh(W.x + W_in.e + b) - x) >> s), lane by lane. See ReferenceBrain.step.`,
    `    function step(uint256[2] memory x, uint256 e, uint256 leakShift) public pure returns (uint256[2] memory next) {`,
    `        // forge-lint: disable-next-line(require-revert-in-loop)`,
    `        if (leakShift != 1 && leakShift != 2) revert InvalidLeakShift(leakShift);`,
    ...emitStep(res),
    `    }`,
    ``,
    `    /// @notice The q90 forecast w.[x; f; 1] in Q24. See ReferenceBrain.predict.`,
    `    function predict(uint256[6] memory w, uint256[2] memory x, uint256 f) public pure returns (int256 qQ24) {`,
    ...emitPredict(),
    `    }`,
    ``,
    `    /// @notice One NLMS pinball step (tau = 0.9, clip +-8). See ReferenceBrain.update.`,
    `    function update(uint256[6] memory w, uint256[2] memory x, uint256 f, int256 yQ24, int256 qQ24, uint256 etaQ24)`,
    `        public`,
    `        pure`,
    `        returns (uint256[6] memory next)`,
    `    {`,
    `        uint256 eta = etaQ24 & (FREEZE_BIAS - 1);`,
    `        if (eta > ETA_MAX) revert EtaTooLarge(etaQ24);`,
    ...emitUpdate(),
    `    }`,
    ``,
    `    /// @notice The LIN baseline's forecast v.[f; 1] in Q24. See ReferenceBrain.predictLin.`,
    `    function predictLin(uint256[2] memory v, uint256 f) public pure returns (int256 qQ24) {`,
    ...emitPredictLin(),
    `    }`,
    ``,
    `    /// @notice The LIN baseline's NLMS step. See ReferenceBrain.updateLin.`,
    `    function updateLin(uint256[2] memory v, uint256 f, int256 yQ24, int256 qQ24, uint256 etaQ24)`,
    `        public`,
    `        pure`,
    `        returns (uint256[2] memory next)`,
    `    {`,
    `        uint256 eta = etaQ24 & (FREEZE_BIAS - 1);`,
    `        if (eta > ETA_MAX) revert EtaTooLarge(etaQ24);`,
    ...emitUpdateLin(),
    `    }`,
    ``,
    `    /// @notice f1 = 4u - 2 and f2 = -1/2 log2(max(1 - u, 2^-16)) in Q12. See ReferenceBrain.levelFeatures.`,
    `    function levelFeatures(uint256 uWad) public pure returns (int256 f1Q12, int256 f2Q12) {`,
    ...emitLevelFeatures(),
    `    }`,
    `}`,
    ``,
    `// forgefmt: disable-end`,
    ``,
  );
  return out.join("\n");
}

// ---- CLI -----------------------------------------------------------------------------------------------------------------

export const REPO_ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "..");

function main(argv: string[]): void {
  let seed: Hex = RESEARCH_SEED;
  let outDir = join(REPO_ROOT, "src", "brain");
  let check = false;
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]!;
    if (a === "--seed") seed = normalizeSeed(argv[++i] ?? "");
    else if (a === "--out-dir") outDir = resolve(argv[++i] ?? "");
    else if (a === "--check") check = true;
    else throw new Error(`unknown argument ${a}; usage: gen/brain.ts [--seed 0x..] [--out-dir dir] [--check]`);
  }
  const files: Record<string, string> = {
    "ForesightBrain.sol": generateBrain(seed),
    "BrainSeed.sol": generateSeedFile(seed),
  };
  if (check) {
    let ok = true;
    for (const [name, content] of Object.entries(files)) {
      let current = "";
      try {
        current = readFileSync(join(outDir, name), "utf8");
      } catch {
        // missing file: reported below
      }
      if (current !== content) {
        console.error(`gen/brain.ts --check: ${name} differs from the generator output for seed ${seed}`);
        ok = false;
      }
    }
    if (!ok) process.exit(1);
    console.log(`gen/brain.ts --check: up to date (seed ${seed})`);
    return;
  }
  mkdirSync(outDir, { recursive: true });
  for (const [name, content] of Object.entries(files)) writeFileSync(join(outDir, name), content);
  console.log(`wrote ${Object.keys(files).join(", ")} to ${outDir} (seed ${seed})`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) main(process.argv.slice(2));
