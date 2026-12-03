// Foresight brain twin: a bit-exact BigInt implementation of src/brain/ReferenceBrain.sol (docs/brain-api.md).
//
// Every function here returns exactly what the Solidity libraries return, bit for bit, for every input the libraries
// accept, and throws a BrainError where they revert. test/brain/Differential.t.sol replays vectors produced by this
// file (twin/vectors.ts) against ReferenceBrain and ForesightBrain; gen/brain.ts uses `deriveReservoir` to write the
// reservoir into ForesightBrain as bytecode immediates.
//
// Formats (see ReferenceBrain.sol for the full statement):
//   x  reservoir state  32 x int16 Q14, 16 lanes per word, lane i at bits [16i, 16i+16)      uint256[2]
//   e  event input       8 x int16 Q12, lanes 0..7 of one word (higher bits ignored)          uint256
//   f  features         10 x int16 Q12, lanes 0..9 of one word (higher bits ignored)          uint256
//   w  q90 head         43 x int32 Q8.24 over z = [x; f; 1], 8 lanes per word, lanes 43..47 unused   uint256[6]
//   v  LIN head         11 x int32 Q8.24 over [f; 1], lanes 11..15 unused                     uint256[2]
//   q, y                 int256 Q24;  eta  uint256 Q24, bit 255 = freeze the head bias
import { encodeAbiParameters, keccak256, toBytes, type Hex } from "viem";

// ---- dimensions ------------------------------------------------------------------------------------------------------
export const N = 32; // reservoir units
export const K = 4; // recurrent non-zeros per row
export const K_IN = 2; // input non-zeros per row
export const E_LANES = 8;
export const F_LANES = 10;
export const D = 43; // champion head: [x(32); f(10); 1]
export const D_LIN = 11; // LIN head: [f(10); 1]

// ---- number-format constants (identical in ReferenceBrain.sol) -------------------------------------------------------
export const ONE_Q14 = 1n << 14n;
export const W_REC_Q14 = 3686n; // 0.225 * 2^14 = 3686.4 -> 3686 (row L1 norm 4 * 3686 / 2^14 = 0.89990 <= 0.9)
export const W_IN_Q14 = 8192n; // 0.5, exact
export const BIAS_Q14 = 1638n; // 0.1 * 2^14 = 1638.4 -> 1638
export const P_CLAMP_Q28 = 3n << 28n; // |p| >= 3 saturates rtanh to +-1 (the formula is exactly 1 at p = 3)
export const C27_Q56 = 27n << 56n;
export const WEIGHT_CLIP = 1n << 27n; // 8.0 in Q8.24
export const FREEZE_BIAS = 1n << 255n;
export const ETA_MAX = 1n << 24n; // eta <= 1.0
export const EPS_Q28 = 1n << 24n; // epsilon = 2^-4 in Q28
export const WAD = 10n ** 18n;
export const FREE_MIN_WAD = WAD >> 16n; // 2^-16 in WAD, exact: 15258789062500
export const LOG2_FRAC_BITS = 24n;
export const INT16_MAX = 32767n;
export const INT16_MIN = -32768n;

export type Word2 = readonly [bigint, bigint];
export type Word6 = readonly [bigint, bigint, bigint, bigint, bigint, bigint];

/** The old development seed: keccak256("foresight-dev-seed"). */
export const DEV_SEED: Hex = keccak256(toBytes("foresight-dev-seed"));

/** The seed v1.2 deploys (spec-v1.2 D11): research's fixed provisional seed, keccak256("foresight/research/provisional-seed-v1").
 * The S0.1c/S0.1d twin results were computed with this reservoir, so the deployed brain runs the reservoir that was studied. */
export const RESEARCH_SEED: Hex = keccak256(toBytes("foresight/research/provisional-seed-v1"));

/** Mirrors the Solidity custom errors: `InvalidLeakShift(uint256)` and `EtaTooLarge(uint256)`. */
export class BrainError extends Error {
  constructor(
    readonly error: "InvalidLeakShift" | "EtaTooLarge",
    readonly arg: bigint,
  ) {
    super(`${error}(${arg})`);
    this.name = "BrainError";
  }
}

// ---- rounding and saturation -----------------------------------------------------------------------------------------

/** v / 2^s rounded half to even (s >= 1). `>>` on a BigInt is an arithmetic (floor) shift, like Solidity's. */
export function rshiftHalfEven(v: bigint, s: bigint): bigint {
  let q = v >> s;
  const rem = v - (q << s); // in [0, 2^s)
  const half = 1n << (s - 1n);
  if (rem > half || (rem === half && (q & 1n) === 1n)) q += 1n;
  return q;
}

/** n / d rounded half to even, d > 0. BigInt `/` truncates toward zero and `%` takes the dividend's sign, like Solidity. */
export function divHalfEven(n: bigint, d: bigint): bigint {
  let q = n / d;
  const r = n % d;
  const twiceR = 2n * (r < 0n ? -r : r);
  if (twiceR > d || (twiceR === d && (q & 1n) === 1n)) q += n < 0n ? -1n : 1n;
  return q;
}

export const sat16 = (v: bigint): bigint => (v > INT16_MAX ? INT16_MAX : v < INT16_MIN ? INT16_MIN : v);
export const clip = (v: bigint, b: bigint): bigint => (v > b ? b : v < -b ? -b : v);

// ---- lanes -----------------------------------------------------------------------------------------------------------
export const lane16 = (word: bigint, i: number): bigint => BigInt.asIntN(16, word >> BigInt(16 * i));
export const lane32 = (word: bigint, i: number): bigint => BigInt.asIntN(32, word >> BigInt(32 * i));
export const xLane = (x: Word2, i: number): bigint => lane16(x[i >> 4]!, i & 15);

/** Replaces lane i (width bits) of `word` with the two's-complement encoding of v. */
export function putLane(word: bigint, i: number, width: number, v: bigint): bigint {
  const shift = BigInt(width * i);
  const mask = ((1n << BigInt(width)) - 1n) << shift;
  return (word & ~mask) | (BigInt.asUintN(width, v) << shift);
}

/** Packs int16 lanes, 16 per word. */
export function pack16(lanes: readonly bigint[]): bigint[] {
  const words = new Array<bigint>(Math.ceil(lanes.length / 16)).fill(0n);
  lanes.forEach((v, i) => (words[i >> 4] = putLane(words[i >> 4]!, i & 15, 16, v)));
  return words;
}

/** Packs int32 lanes, 8 per word, into `nWords` words (unused lanes zero). */
export function pack32(lanes: readonly bigint[], nWords: number): bigint[] {
  const words = new Array<bigint>(nWords).fill(0n);
  lanes.forEach((v, i) => (words[i >> 3] = putLane(words[i >> 3]!, i & 7, 32, v)));
  return words;
}

export const unpack32 = (words: readonly bigint[], n: number): bigint[] =>
  Array.from({ length: n }, (_, i) => lane32(words[i >> 3]!, i & 7));

// ---- reservoir derivation from the seed ------------------------------------------------------------------------------

export interface ReservoirRow {
  cols: number[]; // K distinct state lanes
  neg: boolean[]; // sign of each recurrent weight (true = -0.225)
  ins: number[]; // K_IN distinct event-input lanes
  inNeg: boolean[]; // sign of each input weight (true = -0.5)
  bias: -1 | 0 | 1; // bias in units of 0.1
}

export interface Reservoir {
  seed: Hex;
  rows: ReservoirRow[];
}

/** uint256(keccak256(abi.encode(seed, tag, r, k))): the tag is ABI-encoded as a dynamic `string`. */
export function slotHash(seed: Hex, tag: "W" | "Win" | "b", r: number, k: number): bigint {
  return BigInt(
    keccak256(
      encodeAbiParameters(
        [{ type: "bytes32" }, { type: "string" }, { type: "uint256" }, { type: "uint256" }],
        [seed, tag, BigInt(r), BigInt(k)],
      ),
    ),
  );
}

/**
 * The reservoir for `seed`, exactly as ReferenceBrain derives it:
 * - recurrent slot (r, k), k < 4: h = slotHash(seed, "W", r, k); column = bits 0..4 of h, moved to the next free
 *   column (mod 32) while it repeats an earlier slot of the row; negative iff bit 255 of h is set.
 * - input slot (r, j), j < 2: h = slotHash(seed, "Win", r, j); lane = bits 0..2 of h, probed the same way (mod 8);
 *   negative iff bit 255.
 * - bias: h = slotHash(seed, "b", r, 0); bias = (h mod 3) - 1, in units of 0.1.
 */
export function deriveReservoir(seed: Hex): Reservoir {
  const rows: ReservoirRow[] = [];
  for (let r = 0; r < N; r++) {
    const cols: number[] = [];
    const neg: boolean[] = [];
    for (let k = 0; k < K; k++) {
      const h = slotHash(seed, "W", r, k);
      let c = Number(h & 31n);
      while (cols.includes(c)) c = (c + 1) & 31;
      cols.push(c);
      neg.push(h >> 255n === 1n);
    }
    const ins: number[] = [];
    const inNeg: boolean[] = [];
    for (let j = 0; j < K_IN; j++) {
      const h = slotHash(seed, "Win", r, j);
      let d = Number(h & 7n);
      while (ins.includes(d)) d = (d + 1) & 7;
      ins.push(d);
      inNeg.push(h >> 255n === 1n);
    }
    const bias = (Number(slotHash(seed, "b", r, 0) % 3n) - 1) as -1 | 0 | 1;
    rows.push({ cols, neg, ins, inNeg, bias });
  }
  return { seed, rows };
}

// ---- activation ------------------------------------------------------------------------------------------------------

/**
 * rtanh(p) = p(27 + p^2) / (27 + 9p^2) for |p| < 3 and +-1 beyond, as an exact fraction: for p in Q28, with p clamped
 * to [-3, 3] (the formula is exactly +-1 at +-3, so this is the same rule), t = 27 * 2^56 + p^2 and u = 27 * 2^56 + 9p^2:
 * rtanh(p) = (p t / u) / 2^28, i.e. num = p t (Q84) over den = u (Q56).
 */
export function rtanhRatio(pQ28: bigint): { num: bigint; den: bigint } {
  const p = pQ28 > P_CLAMP_Q28 ? P_CLAMP_Q28 : pQ28 < -P_CLAMP_Q28 ? -P_CLAMP_Q28 : pQ28;
  const p2 = p * p;
  return { num: p * (C27_Q56 + p2), den: C27_Q56 + 9n * p2 };
}

/** rtanh(p) in Q14 for p in Q28, rounded half to even (for inspection; `step` keeps the fraction exact). */
export function rtanhQ14(pQ28: bigint): bigint {
  const { num, den } = rtanhRatio(pQ28);
  return divHalfEven(num, den << 14n);
}

/** The pre-activation of row r in Q28 (exact): W.x + W_in.e + b. */
export function preActivationQ28(row: ReservoirRow, x: Word2, e: bigint): bigint {
  let sumX = 0n;
  row.cols.forEach((c, k) => (sumX += row.neg[k] ? -xLane(x, c) : xLane(x, c)));
  let sumE = 0n;
  row.ins.forEach((d, j) => (sumE += row.inNeg[j] ? -lane16(e, d) : lane16(e, d)));
  return W_REC_Q14 * sumX + W_IN_Q14 * sumE * 4n + BigInt(row.bias) * BIAS_Q14 * ONE_Q14;
}

// ---- the brain -------------------------------------------------------------------------------------------------------

/**
 * x <- x + ((rtanh(W.x + W_in.e + b) - x) >> s), lane by lane, computed exactly and rounded once (half to even):
 * x' = x + round((p t - 2^14 x u) / (2^(s+14) u)), with rtanh(p) = p t / (2^28 u) from `rtanhRatio`. The exact value
 * lies between x and rtanh(p), so x' always fits int16 (the saturation never binds).
 */
export function step(res: Reservoir, x: Word2, e: bigint, leakShift: bigint): [bigint, bigint] {
  if (leakShift !== 1n && leakShift !== 2n) throw new BrainError("InvalidLeakShift", leakShift);
  const next: bigint[] = [];
  for (let r = 0; r < N; r++) {
    const { num, den } = rtanhRatio(preActivationQ28(res.rows[r]!, x, e));
    const xr = xLane(x, r);
    next.push(sat16(xr + divHalfEven(num - ((xr * den) << 14n), den << (leakShift + 14n))));
  }
  const [w0, w1] = pack16(next);
  return [w0!, w1!];
}

/** z = [x(32); f(10); 1] with every component in Q14: x as is, f << 2 (Q12 -> Q14), and 1 = 2^14. */
export function zChampion(x: Word2, f: bigint): bigint[] {
  const z: bigint[] = [];
  for (let i = 0; i < N; i++) z.push(xLane(x, i));
  for (let j = 0; j < F_LANES; j++) z.push(lane16(f, j) * 4n);
  z.push(ONE_Q14);
  return z;
}

/** z = [f(10); 1] in Q14. */
export function zLin(f: bigint): bigint[] {
  const z: bigint[] = [];
  for (let j = 0; j < F_LANES; j++) z.push(lane16(f, j) * 4n);
  z.push(ONE_Q14);
  return z;
}

/** q = w.z in Q24: the exact Q38 sum, shifted right by 14 with one half-even rounding. */
export function readout(w: readonly bigint[], z: readonly bigint[]): bigint {
  let acc = 0n;
  for (let i = 0; i < z.length; i++) acc += w[i]! * z[i]!;
  return rshiftHalfEven(acc, 14n);
}

/**
 * NLMS pinball step on lanes: w_i <- clip(w_i + round(eta (0.9 - 1{y<q}) z_i / (eps + |z|^2)), +-8), each increment
 * computed exactly and rounded once (half to even) to Q24. The last lane is the bias; the FREEZE_BIAS flag (bit 255 of
 * etaQ24) leaves it untouched. The norm always includes every component of z.
 */
export function nlms(w: readonly bigint[], z: readonly bigint[], yQ24: bigint, qQ24: bigint, etaQ24: bigint): bigint[] {
  const frozen = (etaQ24 & FREEZE_BIAS) !== 0n;
  const eta = etaQ24 & (FREEZE_BIAS - 1n);
  if (eta > ETA_MAX) throw new BrainError("EtaTooLarge", etaQ24);
  let normQ28 = EPS_Q28;
  for (const zi of z) normQ28 += zi * zi;
  const g = yQ24 < qQ24 ? -1n : 9n; // 10 * (0.9 - 1{y < q})
  const scale = eta * g * ONE_Q14; // eta (Q24) * g * 2^14
  const den = 10n * normQ28;
  return w.map((wi, i) => {
    if (frozen && i === z.length - 1) return wi;
    return clip(wi + divHalfEven(scale * z[i]!, den), WEIGHT_CLIP);
  });
}

export function predict(w: Word6, x: Word2, f: bigint): bigint {
  return readout(unpack32(w, D), zChampion(x, f));
}

/** Rewrites lanes 0..n-1 (int32) of `words`; bits of the lanes beyond n are carried over unchanged. */
function writeLanes32(words: readonly bigint[], lanes: readonly bigint[]): bigint[] {
  const out = [...words];
  lanes.forEach((v, i) => (out[i >> 3] = putLane(out[i >> 3]!, i & 7, 32, v)));
  return out;
}

export function update(w: Word6, x: Word2, f: bigint, yQ24: bigint, qQ24: bigint, etaQ24: bigint): bigint[] {
  return writeLanes32(w, nlms(unpack32(w, D), zChampion(x, f), yQ24, qQ24, etaQ24));
}

export function predictLin(v: Word2, f: bigint): bigint {
  return readout(unpack32(v, D_LIN), zLin(f));
}

export function updateLin(v: Word2, f: bigint, yQ24: bigint, qQ24: bigint, etaQ24: bigint): bigint[] {
  return writeLanes32(v, nlms(unpack32(v, D_LIN), zLin(f), yQ24, qQ24, etaQ24));
}

// ---- features: level and log free liquidity ---------------------------------------------------------------------------

/** floor(log2 v) for v > 0. */
export function msb(v: bigint): bigint {
  if (v <= 0n) throw new RangeError("msb(0)");
  let n = 0n;
  while (v > 1n) {
    v >>= 1n;
    n++;
  }
  return n;
}

/**
 * log2(v) in Q24 for v > 0: the integer part is msb(v); the 24 fractional bits come from repeated squaring of the
 * mantissa normalized to [1, 2) in Q127, each square truncated (floor) back to Q127.
 */
export function log2Q24(v: bigint): bigint {
  const n = msb(v);
  let m = n <= 127n ? v << (127n - n) : v >> (n - 127n);
  let frac = 0n;
  for (let i = LOG2_FRAC_BITS; i > 0n; i--) {
    m = (m * m) >> 127n;
    if (m >= 1n << 128n) {
      frac |= 1n << (i - 1n);
      m >>= 1n;
    }
  }
  return (n << LOG2_FRAC_BITS) | frac;
}

export const LOG2_WAD_Q24 = log2Q24(WAD);

/** f1 = 4u - 2 and f2 = -1/2 log2(max(1 - u, 2^-16)), both int16 Q12, for u in WAD (clamped to [0, 1]). */
export function levelFeatures(uWad: bigint): [bigint, bigint] {
  const u = uWad > WAD ? WAD : uWad;
  const f1 = divHalfEven(u * 16384n, WAD) - 8192n;
  let free = WAD - u;
  if (free < FREE_MIN_WAD) free = FREE_MIN_WAD;
  const l = LOG2_WAD_Q24 - log2Q24(free); // -log2(1 - u) in Q24, in [0, 16]
  let f2 = rshiftHalfEven(l, 13n); // (l / 2) in Q12 = l_Q24 / 2^13
  if (f2 > INT16_MAX) f2 = INT16_MAX;
  return [f1, f2];
}

// ---- convenience: a brain bound to one seed --------------------------------------------------------------------------

export interface Brain {
  seed(): Hex;
  reservoir: Reservoir;
  step(x: Word2, e: bigint, leakShift: bigint): [bigint, bigint];
  predict(w: Word6, x: Word2, f: bigint): bigint;
  update(w: Word6, x: Word2, f: bigint, yQ24: bigint, qQ24: bigint, etaQ24: bigint): bigint[];
  predictLin(v: Word2, f: bigint): bigint;
  updateLin(v: Word2, f: bigint, yQ24: bigint, qQ24: bigint, etaQ24: bigint): bigint[];
  levelFeatures(uWad: bigint): [bigint, bigint];
}

export function makeBrain(seed: Hex = DEV_SEED): Brain {
  const reservoir = deriveReservoir(seed);
  return {
    seed: () => seed,
    reservoir,
    step: (x, e, s) => step(reservoir, x, e, s),
    predict,
    update,
    predictLin,
    updateLin,
    levelFeatures,
  };
}

// ---- float64 model (for property tests and research; NOT bit-exact) ---------------------------------------------------

export const rtanhFloat = (p: number): number => (Math.abs(p) >= 3 ? Math.sign(p) : (p * (27 + p * p)) / (27 + 9 * p * p));

const W_REC = Number(W_REC_Q14) / 2 ** 14; // 0.224975... (0.225 quantized to Q14)
const W_IN = Number(W_IN_Q14) / 2 ** 14; // 0.5
const BIAS = Number(BIAS_Q14) / 2 ** 14; // 0.099975... (0.1 quantized to Q14)

/** The real-valued reservoir map with the fixed-point model's (quantized) weights, on real state and input. */
export function stepFloat(res: Reservoir, x: readonly number[], e: readonly number[], leakShift: number): number[] {
  return res.rows.map((row, r) => {
    let p = row.bias * BIAS;
    row.cols.forEach((c, k) => (p += (row.neg[k] ? -W_REC : W_REC) * x[c]!));
    row.ins.forEach((d, j) => (p += (row.inNeg[j] ? -W_IN : W_IN) * e[d]!));
    return x[r]! + (rtanhFloat(p) - x[r]!) / 2 ** leakShift;
  });
}
