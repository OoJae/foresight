// Writes the brain's differential vectors, test/vectors/brain/*.json, from the twin (twin/brain.ts).
//
//   npx tsx twin/vectors.ts                 # dev seed; must match src/brain/BrainSeed.sol
//   npx tsx twin/vectors.ts --seed 0x..     # after `gen/brain.ts --seed 0x..`
//   npx tsx twin/vectors.ts --check         # regenerate in memory and fail if the committed files differ
//
// Each file holds ABI-encoded calls and results for one function: `inputs[i]` is abi.encode(args) (the calldata after
// the selector) and `outputs[i]` is abi.encode(returns) (the return data). test/brain/Differential.t.sol sends
// selector ++ inputs[i] to ReferenceBrain and to ForesightBrain and requires both to return exactly outputs[i].
// Randomness comes from keccak256 of a counter, so the files are a pure function of the seed.
import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { encodeAbiParameters, encodePacked, keccak256, toFunctionSelector, type Hex } from "viem";

import {
  D,
  RESEARCH_SEED,
  FREE_MIN_WAD,
  FREEZE_BIAS,
  ETA_MAX,
  WAD,
  WEIGHT_CLIP,
  deriveReservoir,
  levelFeatures,
  pack16,
  pack32,
  predict,
  predictLin,
  step,
  update,
  updateLin,
  type Reservoir,
  type Word2,
  type Word6,
} from "./brain.ts";

export const REPO_ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "..");
export const VECTOR_DIR = join(REPO_ROOT, "test", "vectors", "brain");

// ---- deterministic randomness ----------------------------------------------------------------------------------------

export class Rng {
  private counter = 0n;
  constructor(private readonly tag: string) {}
  word(): bigint {
    return BigInt(keccak256(encodePacked(["string", "uint256"], [this.tag, this.counter++])));
  }
  below(n: bigint): bigint {
    return n <= 0n ? 0n : this.word() % n;
  }
  range(lo: bigint, hi: bigint): bigint {
    return lo + this.below(hi - lo + 1n);
  }
  chance(pct: number): boolean {
    return Number(this.below(100n)) < pct;
  }
  pick<T>(xs: readonly T[]): T {
    return xs[Number(this.below(BigInt(xs.length)))]!;
  }
}

type Mode16 = "full" | "unit" | "small" | "edge" | "zero";
const EDGE16 = [-32768n, -32767n, -16385n, -16384n, -8192n, -1n, 0n, 1n, 8192n, 16384n, 16385n, 32766n, 32767n];

function int16(rng: Rng, mode: Mode16): bigint {
  switch (mode) {
    case "full":
      return BigInt.asIntN(16, rng.word());
    case "unit":
      return rng.range(-16384n, 16384n);
    case "small":
      return rng.range(-1024n, 1024n);
    case "edge":
      return rng.pick(EDGE16);
    case "zero":
      return 0n;
  }
}

function lanes16(rng: Rng, n: number): bigint[] {
  const profile = rng.pick(["full", "unit", "small", "mixed", "mixed", "edge"] as const);
  return Array.from({ length: n }, () =>
    int16(rng, profile === "mixed" ? rng.pick(["full", "unit", "small", "edge", "zero"] as const) : profile),
  );
}

/** One word of int16 lanes 0..n-1; the bits above lane n-1 are random garbage 30% of the time (ignored by the brain). */
function word16(rng: Rng, n: number): bigint {
  let w = pack16(lanes16(rng, n))[0]!;
  if (rng.chance(30)) w |= (rng.word() >> BigInt(16 * n)) << BigInt(16 * n);
  return w;
}

const state = (rng: Rng): Word2 => {
  const [a, b] = pack16(lanes16(rng, 32));
  return [a!, b!];
};

type Mode32 = "clip" | "small" | "full" | "edge";
const EDGE32 = [
  0n, 1n, -1n, WEIGHT_CLIP, -WEIGHT_CLIP, WEIGHT_CLIP - 1n, -WEIGHT_CLIP + 1n, WEIGHT_CLIP + 1n, -WEIGHT_CLIP - 1n,
  2147483647n, -2147483648n,
];

function int32(rng: Rng, mode: Mode32): bigint {
  switch (mode) {
    case "clip":
      return rng.range(-WEIGHT_CLIP, WEIGHT_CLIP);
    case "small":
      return rng.range(-(1n << 22n), 1n << 22n);
    case "full":
      return BigInt.asIntN(32, rng.word());
    case "edge":
      return rng.pick(EDGE32);
  }
}

/** `nWords` words of int32 lanes, `n` of them used; unused lanes carry random garbage half of the time. */
function weights(rng: Rng, n: number, nWords: number): bigint[] {
  const profile = rng.pick(["clip", "clip", "small", "small", "full", "mixed", "edge"] as const);
  const lanes = Array.from({ length: n }, () =>
    int32(rng, profile === "mixed" ? rng.pick(["clip", "small", "full", "edge"] as const) : profile),
  );
  const words = pack32(lanes, nWords);
  if (rng.chance(50)) {
    const used = BigInt(32 * (n - 8 * (nWords - 1)));
    words[nWords - 1] = words[nWords - 1]! | ((rng.word() >> used) << used);
  }
  return words;
}

const Q24 = 1n << 24n;
function q24(rng: Rng): bigint {
  const mode = rng.pick(["unit", "unit", "unit", "wide", "extreme"] as const);
  if (mode === "unit") return rng.range(-(Q24 >> 2n), Q24 + (Q24 >> 2n));
  if (mode === "wide") return rng.range(-(Q24 << 7n), Q24 << 7n);
  return BigInt.asIntN(256, rng.word());
}

function labelAndForecast(rng: Rng): [bigint, bigint] {
  const q = q24(rng);
  const mode = rng.pick(["indep", "indep", "near", "equal"] as const);
  if (mode === "equal") return [q, q];
  if (mode === "near") return [q + rng.range(-(1n << 18n), 1n << 18n), q];
  return [q24(rng), q];
}

const TYPICAL_ETA = [167772n, 335544n, 671089n]; // 0.01, 0.02, 0.04 in Q24
function eta(rng: Rng): bigint {
  const mode = rng.pick(["typical", "typical", "uniform", "zero", "max"] as const);
  const e =
    mode === "typical" ? rng.pick(TYPICAL_ETA) : mode === "uniform" ? rng.range(0n, ETA_MAX) : mode === "zero" ? 0n : ETA_MAX;
  return rng.chance(50) ? e | FREEZE_BIAS : e;
}

// ---- edge-case material ----------------------------------------------------------------------------------------------

/** Utilizations named in the spec's test list, plus the boundaries around them. */
export const EDGE_U: { label: string; u: bigint }[] = [
  { label: "u=0", u: 0n },
  { label: "u=1wei", u: 1n },
  { label: "u=0.5", u: WAD / 2n },
  { label: "u=0.81", u: (WAD * 81n) / 100n },
  { label: "u=0.95", u: (WAD * 95n) / 100n },
  { label: "u=0.996", u: (WAD * 996n) / 1000n },
  { label: "u=0.999", u: (WAD * 999n) / 1000n },
  { label: "1-u=2^-16", u: WAD - FREE_MIN_WAD },
  { label: "1-u=2^-16+1wei", u: WAD - FREE_MIN_WAD - 1n },
  { label: "1-u=2^-16-1wei", u: WAD - FREE_MIN_WAD + 1n },
  { label: "1-u=2^-15", u: WAD - 2n * FREE_MIN_WAD },
  { label: "u=1-1wei", u: WAD - 1n },
  { label: "u=1.0", u: WAD },
  { label: "u=1.0+1wei", u: WAD + 1n },
  { label: "u=2.0", u: 2n * WAD },
  { label: "u=max", u: (1n << 256n) - 1n },
];

/** A feature word holding f1, f2 of `u` in lanes 0, 1 and random features elsewhere. */
function featuresAt(rng: Rng, u: bigint): bigint {
  const [f1, f2] = levelFeatures(u);
  const lanes = [f1, f2, ...Array.from({ length: 8 }, () => int16(rng, "small"))];
  return pack16(lanes)[0]!;
}

const xsAt = (v: bigint): Word2 => {
  const [a, b] = pack16(new Array(32).fill(v));
  return [a!, b!];
};
const word6 = (ws: bigint[]): Word6 => ws as unknown as Word6;
const word2 = (ws: bigint[]): Word2 => [ws[0] ?? 0n, ws[1] ?? 0n];

// ---- vector files ----------------------------------------------------------------------------------------------------

export interface VectorFile {
  function: string;
  selector: Hex;
  seed: Hex;
  generator: string;
  count: number;
  labels: string[];
  inputs: Hex[];
  outputs: Hex[];
}

type P = { type: string }[];
const u256 = { type: "uint256" };
const i256 = { type: "int256" };
const u2 = { type: "uint256[2]" };
const u6 = { type: "uint256[6]" };

class Builder {
  readonly labels: string[] = [];
  readonly inputs: Hex[] = [];
  readonly outputs: Hex[] = [];
  constructor(
    readonly signature: string,
    readonly inTypes: P,
    readonly outTypes: P,
  ) {}
  add(label: string, args: unknown[], result: unknown[]): void {
    this.labels.push(label);
    this.inputs.push(encodeAbiParameters(this.inTypes, args));
    this.outputs.push(encodeAbiParameters(this.outTypes, result));
  }
  file(seed: Hex): VectorFile {
    return {
      function: this.signature,
      selector: toFunctionSelector(this.signature),
      seed,
      generator: "twin/vectors.ts",
      count: this.inputs.length,
      labels: this.labels,
      inputs: this.inputs,
      outputs: this.outputs,
    };
  }
}

function stepVectors(res: Reservoir): Builder {
  const b = new Builder("step(uint256[2],uint256,uint256)", [u2, u256, u256], [u2]);
  const call = (label: string, x: Word2, e: bigint, s: bigint) => b.add(label, [x, e, s], [step(res, x, e, s)]);
  const rng = new Rng("brain/step");
  for (const s of [1n, 2n]) {
    call(`edge:zero s=${s}`, [0n, 0n], 0n, s);
    call(`edge:x=max s=${s}`, xsAt(32767n), 0n, s);
    call(`edge:x=min s=${s}`, xsAt(-32768n), 0n, s);
    call(`edge:x=1.0 s=${s}`, xsAt(16384n), 0n, s);
    call(`edge:x=-1.0 s=${s}`, xsAt(-16384n), 0n, s);
    call(`edge:e=max s=${s}`, [0n, 0n], pack16(new Array(8).fill(32767n))[0]!, s);
    call(`edge:e=min s=${s}`, [0n, 0n], pack16(new Array(8).fill(-32768n))[0]!, s);
    call(`edge:e=max,x=min s=${s}`, xsAt(-32768n), pack16(new Array(8).fill(32767n))[0]!, s);
    call(`edge:e garbage above lane 7 s=${s}`, [0n, 0n], ((1n << 128n) - 1n) << 128n, s);
    // trajectories from rest: realistic states (mostly small inputs, occasional shocks)
    let x: Word2 = [0n, 0n];
    for (let t = 0; t < 60; t++) {
      const e = pack16(
        Array.from({ length: 8 }, () => (rng.chance(10) ? int16(rng, "full") : rng.range(-2048n, 2048n))),
      )[0]!;
      call(`trajectory s=${s} t=${t}`, x, e, s);
      x = step(res, x, e, s);
    }
  }
  for (let i = 0; i < 560; i++) call("random", state(rng), word16(rng, 8), rng.pick([1n, 2n]));
  return b;
}

function predictVectors(): Builder {
  const b = new Builder("predict(uint256[6],uint256[2],uint256)", [u6, u2, u256], [i256]);
  const call = (label: string, w: Word6, x: Word2, f: bigint) => b.add(label, [w, x, f], [predict(w, x, f)]);
  const rng = new Rng("brain/predict");
  const zero6 = word6([0n, 0n, 0n, 0n, 0n, 0n]);
  call("edge:zero", zero6, [0n, 0n], 0n);
  // rounding ties: w0 = 1 ulp, x0 = k * 2^13 gives (k/2) ulp of q
  for (const x0 of [8192n, 3n * 8192n, -8192n, -3n * 8192n, 8191n, 8193n, -8193n])
    call(`edge:tie x0=${x0}`, word6(pack32([1n], 6)), word2(pack16([x0])), 0n);
  call("edge:bias only", word6(pack32([...new Array(42).fill(0n), 5n << 24n], 6)), [0n, 0n], 0n);
  call("edge:max magnitude", word6(pack32(new Array(D).fill(-2147483648n), 6)), xsAt(-32768n), pack16(new Array(10).fill(-32768n))[0]!);
  call("edge:clip weights x=max", word6(pack32(new Array(D).fill(WEIGHT_CLIP), 6)), xsAt(32767n), pack16(new Array(10).fill(32767n))[0]!);
  call("edge:unused lanes garbage", word6([0n, 0n, 0n, 0n, 0n, ((1n << 160n) - 1n) << 96n]), xsAt(16384n), 0n);
  for (const { label, u } of EDGE_U)
    call(`edge:features ${label}`, word6(weights(rng, D, 6)), state(rng), featuresAt(rng, u));
  for (let i = 0; i < 420; i++) call("random", word6(weights(rng, D, 6)), state(rng), word16(rng, 10));
  return b;
}

function updateVectors(): Builder {
  const b = new Builder(
    "update(uint256[6],uint256[2],uint256,int256,int256,uint256)",
    [u6, u2, u256, i256, i256, u256],
    [u6],
  );
  const call = (label: string, w: Word6, x: Word2, f: bigint, y: bigint, q: bigint, e: bigint) =>
    b.add(label, [w, x, f, y, q, e], [update(w, x, f, y, q, e)]);
  const rng = new Rng("brain/update");
  const zero6 = word6([0n, 0n, 0n, 0n, 0n, 0n]);
  for (const frozen of [0n, FREEZE_BIAS]) {
    const fz = frozen ? " frozen" : "";
    call(`edge:zero vectors y>q${fz}`, zero6, [0n, 0n], 0n, Q24, 0n, ETA_MAX | frozen);
    call(`edge:zero vectors y<q${fz}`, zero6, [0n, 0n], 0n, 0n, Q24, ETA_MAX | frozen);
    call(`edge:y=q${fz}`, word6(weights(rng, D, 6)), state(rng), word16(rng, 10), Q24 / 2n, Q24 / 2n, 335544n | frozen);
    call(`edge:eta=0${fz}`, word6(weights(rng, D, 6)), state(rng), word16(rng, 10), Q24, 0n, frozen);
    call(`edge:clip +8${fz}`, word6(pack32(new Array(D).fill(WEIGHT_CLIP), 6)), xsAt(32767n), pack16(new Array(10).fill(32767n))[0]!, Q24, 0n, ETA_MAX | frozen);
    call(`edge:clip -8${fz}`, word6(pack32(new Array(D).fill(-WEIGHT_CLIP), 6)), xsAt(32767n), pack16(new Array(10).fill(32767n))[0]!, 0n, Q24, ETA_MAX | frozen);
    call(`edge:weights beyond 8 get clipped${fz}`, word6(pack32(new Array(D).fill(2147483647n), 6)), [0n, 0n], 0n, 0n, 0n, 0n | frozen);
    call(`edge:int32 min weights${fz}`, word6(pack32(new Array(D).fill(-2147483648n), 6)), xsAt(-32768n), 0n, Q24, 0n, ETA_MAX | frozen);
    call(`edge:sentinel in unused lanes${fz}`, word6([0n, 0n, 0n, 0n, 0n, 0xdeadn << 200n]), xsAt(16384n), 0n, Q24, 0n, 671089n | frozen);
    call(`edge:x saturating lanes${fz}`, word6(weights(rng, D, 6)), word2(pack16(Array.from({ length: 32 }, (_, i) => (i % 2 ? 32767n : -32768n)))), word16(rng, 10), Q24, Q24 / 3n, 671089n | frozen);
    for (const { label, u } of EDGE_U) {
      const f = featuresAt(rng, u);
      const [y, q] = labelAndForecast(rng);
      call(`edge:features ${label}${fz}`, word6(weights(rng, D, 6)), state(rng), f, y, q, rng.pick(TYPICAL_ETA) | frozen);
    }
  }
  for (let i = 0; i < 640; i++) {
    const [y, q] = labelAndForecast(rng);
    call("random", word6(weights(rng, D, 6)), state(rng), word16(rng, 10), y, q, eta(rng));
  }
  return b;
}

function predictLinVectors(): Builder {
  const b = new Builder("predictLin(uint256[2],uint256)", [u2, u256], [i256]);
  const call = (label: string, v: Word2, f: bigint) => b.add(label, [v, f], [predictLin(v, f)]);
  const rng = new Rng("brain/predictLin");
  call("edge:zero", [0n, 0n], 0n);
  for (const f0 of [2048n, 3n * 2048n, -2048n, -3n * 2048n]) call(`edge:tie f0=${f0}`, word2(pack32([1n], 2)), pack16([f0])[0]!);
  call("edge:max magnitude", word2(pack32(new Array(11).fill(-2147483648n), 2)), pack16(new Array(10).fill(-32768n))[0]!);
  for (const { label, u } of EDGE_U) call(`edge:features ${label}`, word2(weights(rng, 11, 2)), featuresAt(rng, u));
  for (let i = 0; i < 280; i++) call("random", word2(weights(rng, 11, 2)), word16(rng, 10));
  return b;
}

function updateLinVectors(): Builder {
  const b = new Builder("updateLin(uint256[2],uint256,int256,int256,uint256)", [u2, u256, i256, i256, u256], [u2]);
  const call = (label: string, v: Word2, f: bigint, y: bigint, q: bigint, e: bigint) =>
    b.add(label, [v, f, y, q, e], [updateLin(v, f, y, q, e)]);
  const rng = new Rng("brain/updateLin");
  for (const frozen of [0n, FREEZE_BIAS]) {
    const fz = frozen ? " frozen" : "";
    call(`edge:zero vectors${fz}`, [0n, 0n], 0n, Q24, 0n, ETA_MAX | frozen);
    call(`edge:y=q${fz}`, word2(weights(rng, 11, 2)), word16(rng, 10), Q24, Q24, 335544n | frozen);
    call(`edge:clip +8${fz}`, word2(pack32(new Array(11).fill(WEIGHT_CLIP), 2)), pack16(new Array(10).fill(32767n))[0]!, Q24, 0n, ETA_MAX | frozen);
    call(`edge:clip -8${fz}`, word2(pack32(new Array(11).fill(-WEIGHT_CLIP), 2)), pack16(new Array(10).fill(32767n))[0]!, 0n, Q24, ETA_MAX | frozen);
    call(`edge:weights beyond 8 get clipped${fz}`, word2(pack32(new Array(11).fill(-2147483648n), 2)), 0n, 0n, 0n, frozen);
    call(`edge:sentinel in unused lanes${fz}`, [0n, 0xbeefn << 120n], 0n, Q24, 0n, 671089n | frozen);
    for (const { label, u } of EDGE_U) {
      const [y, q] = labelAndForecast(rng);
      call(`edge:features ${label}${fz}`, word2(weights(rng, 11, 2)), featuresAt(rng, u), y, q, rng.pick(TYPICAL_ETA) | frozen);
    }
  }
  for (let i = 0; i < 360; i++) {
    const [y, q] = labelAndForecast(rng);
    call("random", word2(weights(rng, 11, 2)), word16(rng, 10), y, q, eta(rng));
  }
  return b;
}

function levelFeatureVectors(): Builder {
  const b = new Builder("levelFeatures(uint256)", [u256], [i256, i256]);
  const call = (label: string, u: bigint) => b.add(label, [u], levelFeatures(u));
  const rng = new Rng("brain/levelFeatures");
  for (const { label, u } of EDGE_U) call(`edge:${label}`, u);
  // exact f1 rounding ties: u = (2k + 1) * 1e18 / 2^15
  for (const k of [0n, 1n, 2n, 8191n, 16382n]) call(`edge:f1 tie k=${k}`, (2n * k + 1n) * (WAD >> 15n));
  // powers of two of 1 - u (exact logs)
  for (let j = 1n; j <= 16n; j++) call(`edge:1-u=2^-${j}`, WAD - (WAD >> j));
  for (let i = 0; i < 160; i++) call("random u in [0,1]", rng.range(0n, WAD));
  for (let i = 0; i < 160; i++) call("random u near 1", WAD - rng.range(0n, WAD / 1000n));
  for (let i = 0; i < 40; i++) call("random u > 1", WAD + rng.below(1n << 200n));
  return b;
}

export interface ReservoirFile {
  seed: Hex;
  generator: string;
  cols: number[]; // row-major, 4 per row
  negative: boolean[];
  inputs: number[]; // row-major, 2 per row
  inputNegative: boolean[];
  bias: number[];
}

export function buildVectors(seed: Hex = RESEARCH_SEED): Record<string, VectorFile | ReservoirFile> {
  const res = deriveReservoir(seed);
  const files: Record<string, VectorFile | ReservoirFile> = {
    "step.json": stepVectors(res).file(seed),
    "predict.json": predictVectors().file(seed),
    "update.json": updateVectors().file(seed),
    "predictLin.json": predictLinVectors().file(seed),
    "updateLin.json": updateLinVectors().file(seed),
    "levelFeatures.json": levelFeatureVectors().file(seed),
  };
  files["reservoir.json"] = {
    seed,
    generator: "twin/vectors.ts",
    cols: res.rows.flatMap((r) => r.cols),
    negative: res.rows.flatMap((r) => r.neg),
    inputs: res.rows.flatMap((r) => r.ins),
    inputNegative: res.rows.flatMap((r) => r.inNeg),
    bias: res.rows.map((r) => r.bias),
  };
  return files;
}

export const serialize = (f: unknown): string => JSON.stringify(f, null, 1) + "\n";

function main(argv: string[]): void {
  let seed: Hex = RESEARCH_SEED;
  let check = false;
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === "--seed") seed = (argv[++i] ?? "").toLowerCase() as Hex;
    else if (argv[i] === "--check") check = true;
    else throw new Error(`unknown argument ${argv[i]}; usage: twin/vectors.ts [--seed 0x..] [--check]`);
  }
  const files = buildVectors(seed);
  let total = 0;
  for (const f of Object.values(files)) if ("count" in f) total += f.count;
  if (check) {
    let ok = true;
    for (const [name, f] of Object.entries(files)) {
      let current = "";
      try {
        current = readFileSync(join(VECTOR_DIR, name), "utf8");
      } catch {
        // missing: reported below
      }
      if (current !== serialize(f)) {
        console.error(`twin/vectors.ts --check: ${name} differs from the twin's output`);
        ok = false;
      }
    }
    if (!ok) process.exit(1);
    console.log(`twin/vectors.ts --check: ${total} vectors up to date (seed ${seed})`);
    return;
  }
  mkdirSync(VECTOR_DIR, { recursive: true });
  for (const [name, f] of Object.entries(files)) writeFileSync(join(VECTOR_DIR, name), serialize(f));
  console.log(`wrote ${total} vectors to ${VECTOR_DIR} (seed ${seed})`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) main(process.argv.slice(2));
