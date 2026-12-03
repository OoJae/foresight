// Twin self-checks, numerical properties (contraction / echo state, NLMS calibration, float agreement), and the
// generator's and the vector files' reproducibility. Run: npx vitest run test/ts/brain.test.ts
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { concat, keccak256, numberToHex, pad, stringToHex, toBytes, type Hex } from "viem";
import { describe, expect, it } from "vitest";

import * as B from "../../twin/brain.ts";
import { DEBRUIJN32, REPO_ROOT, deBruijnTable, generateBrain, generateSeedFile, unitGroups } from "../../gen/brain.ts";
import { Rng, VECTOR_DIR, buildVectors, serialize } from "../../twin/vectors.ts";

const Q14 = 2 ** 14;
const Q24 = 2 ** 24;
const committedSeed = (): Hex =>
  readFileSync(join(REPO_ROOT, "src/brain/BrainSeed.sol"), "utf8").match(/BRAIN_SEED = (0x[0-9a-f]{64})/)![1] as Hex;
const SEED = committedSeed();
const brain = B.makeBrain(SEED);

/** Random int16 lanes within +-limit. */
function lanes(rng: Rng, n: number, limit: bigint): bigint[] {
  return Array.from({ length: n }, () => rng.range(-limit, limit));
}
const word2 = (ls: bigint[]): B.Word2 => {
  const [a, b] = B.pack16(ls);
  return [a ?? 0n, b ?? 0n];
};
const xLanes = (x: B.Word2): bigint[] => Array.from({ length: 32 }, (_, i) => B.xLane(x, i));
const dist = (a: B.Word2, b: B.Word2): bigint =>
  xLanes(a).reduce((m, v, i) => {
    const d = v - xLanes(b)[i]!;
    const ad = d < 0n ? -d : d;
    return ad > m ? ad : m;
  }, 0n);

describe("seed derivation", () => {
  it("uses keccak256('foresight-dev-seed') as the development seed", () => {
    expect(B.DEV_SEED).toBe(keccak256(toBytes("foresight-dev-seed")));
  });

  it("commits the D11 research seed, keccak256('foresight/research/provisional-seed-v1'), as BRAIN_SEED", () => {
    expect(B.RESEARCH_SEED).toBe(keccak256(toBytes("foresight/research/provisional-seed-v1")));
    expect(B.RESEARCH_SEED).toBe("0x5718ce975eefc2bef2e5aa53df6077f3b8420f6d454bc8fed0a371d97c215435");
    expect(SEED).toBe(B.RESEARCH_SEED);
  });

  it("hashes abi.encode(seed, string tag, r, k): a 192-byte preimage, rebuilt here by hand", () => {
    for (const tag of ["W", "Win", "b"] as const) {
      const preimage = concat([
        SEED,
        pad(numberToHex(0x80)),
        pad(numberToHex(7)),
        pad(numberToHex(3)),
        pad(numberToHex(tag.length)),
        pad(stringToHex(tag), { dir: "right" }),
      ]);
      expect(B.slotHash(SEED, tag, 7, 3)).toBe(BigInt(keccak256(preimage)));
    }
  });

  it("gives every row 4 distinct columns, 2 distinct inputs and a bias in {-1, 0, 1}, for many seeds", () => {
    const rng = new Rng("test/seeds");
    for (let s = 0; s < 20; s++) {
      const seed = pad(numberToHex(rng.word())) as Hex;
      const res = B.deriveReservoir(seed);
      expect(res.rows).toHaveLength(32);
      for (const row of res.rows) {
        expect(new Set(row.cols).size).toBe(4);
        expect(new Set(row.ins).size).toBe(2);
        row.cols.forEach((c) => expect(c >= 0 && c < 32).toBe(true));
        row.ins.forEach((d) => expect(d >= 0 && d < 8).toBe(true));
        expect([-1, 0, 1]).toContain(row.bias);
      }
    }
  });

  it("keeps ||W||_inf <= 0.9 (4 x 3686 / 2^14 = 0.8999)", () => {
    expect((4 * Number(B.W_REC_Q14)) / Q14).toBeLessThanOrEqual(0.9);
  });

  it("is deterministic", () => {
    expect(B.deriveReservoir(SEED)).toEqual(B.deriveReservoir(SEED));
  });
});

describe("rounding", () => {
  it("shifts round half to even", () => {
    const cases: [bigint, bigint, bigint][] = [
      [1n, 1n, 0n], [3n, 1n, 2n], [5n, 1n, 2n], [-1n, 1n, 0n], [-3n, 1n, -2n], [-5n, 1n, -2n],
      [6n, 2n, 2n], [-6n, 2n, -2n], [7n, 2n, 2n], [5n, 2n, 1n], [-7n, 2n, -2n],
    ];
    for (const [v, s, q] of cases) expect(B.rshiftHalfEven(v, s)).toBe(q);
  });

  it("divisions round half to even, symmetrically", () => {
    const rng = new Rng("test/div");
    for (let i = 0; i < 2000; i++) {
      const n = rng.range(-(1n << 40n), 1n << 40n);
      const d = rng.range(1n, 1n << 20n);
      const q = B.divHalfEven(n, d);
      expect(B.divHalfEven(-n, d)).toBe(-q);
      const err = 2n * (n - q * d); // 2 (n - q d) in [-d, d]
      expect(err >= -d && err <= d).toBe(true);
      if (err === d || err === -d) expect(q & 1n).toBe(0n);
    }
  });
});

describe("rtanh", () => {
  it("is exactly +-1 from |p| = 3 on, odd, monotone, and within 0.0236 of tanh", () => {
    expect(B.rtanhQ14(3n << 28n)).toBe(16384n);
    expect(B.rtanhQ14(-(9n << 28n))).toBe(-16384n);
    let prev = -16385n;
    for (let i = -4000; i <= 4000; i++) {
      const p = (BigInt(i) << 28n) / 1000n; // -4 .. 4
      const a = B.rtanhQ14(p);
      expect(B.rtanhQ14(-p)).toBe(-a);
      expect(a >= prev).toBe(true);
      prev = a;
      const pf = Number(p) / 2 ** 28;
      expect(Math.abs(Number(a) / Q14 - B.rtanhFloat(pf))).toBeLessThanOrEqual(0.5 / Q14 + 1e-12);
      expect(Math.abs(B.rtanhFloat(pf) - Math.tanh(pf))).toBeLessThan(0.0236);
    }
  });

  it("has slope at most 1", () => {
    for (let i = -3000; i < 3000; i++) {
      const a = B.rtanhFloat(i / 1000);
      const b = B.rtanhFloat((i + 1) / 1000);
      expect(b - a).toBeLessThanOrEqual(1 / 1000 + 1e-12);
    }
  });
});

describe("step", () => {
  it("is the real-valued leaky map, rounded once per lane (|error| <= 1/2 ulp)", () => {
    const rng = new Rng("test/step-float");
    for (let i = 0; i < 300; i++) {
      const x = word2(lanes(rng, 32, i % 2 ? 32767n : 16384n));
      const e = B.pack16(lanes(rng, 8, i % 3 ? 4096n : 32767n))[0]!;
      const s = i % 2 ? 2n : 1n;
      const fixed = xLanes(brain.step(x, e, s));
      const xf = xLanes(x).map((v) => Number(v) / Q14);
      const ef = Array.from({ length: 8 }, (_, j) => Number(B.lane16(e, j)) / 4096);
      const real = B.stepFloat(brain.reservoir, xf, ef, Number(s));
      fixed.forEach((v, r) => expect(Math.abs(Number(v) - real[r]! * Q14)).toBeLessThanOrEqual(0.5 + 1e-6));
    }
  });

  it("is a contraction in fixed point: ||step(a) - step(b)|| <= 0.975 ||a - b|| + 1.5 ulp", () => {
    const rng = new Rng("test/contraction");
    for (let i = 0; i < 400; i++) {
      const a = word2(lanes(rng, 32, 32767n));
      const b = i % 2 ? word2(lanes(rng, 32, 32767n)) : word2(xLanes(a).map((v) => B.sat16(v + rng.range(-40n, 40n))));
      const e = B.pack16(lanes(rng, 8, 32767n))[0]!;
      const s = i % 3 ? 2n : 1n;
      const before = dist(a, b);
      const after = dist(brain.step(a, e, s), brain.step(b, e, s));
      expect(1000n * after <= 975n * before + 1500n).toBe(true);
    }
  });

  it("is a 0.95 (s = 1) / 0.975 (s = 2) contraction in real arithmetic", () => {
    const rng = new Rng("test/contraction-float");
    const real = (n: number) => Array.from({ length: n }, () => (Number(rng.below(2000001n)) - 1000000) / 500000);
    for (let i = 0; i < 400; i++) {
      const a = real(32);
      const b = real(32);
      const e = real(8).map((v) => v * 4);
      const s = 1 + (i % 2);
      const fa = B.stepFloat(brain.reservoir, a, e, s);
      const fb = B.stepFloat(brain.reservoir, b, e, s);
      const d0 = Math.max(...a.map((v, k) => Math.abs(v - b[k]!)));
      const d1 = Math.max(...fa.map((v, k) => Math.abs(v - fb[k]!)));
      expect(d1).toBeLessThanOrEqual((1 - 0.1 / 2 ** s) * d0 + 1e-12);
    }
  });

  it("has the echo-state property: any two initial states, same inputs, end in the same state", () => {
    const rng = new Rng("test/echo-state");
    for (const s of [1n, 2n]) {
      let a = word2(lanes(rng, 32, 32767n));
      let b = word2(xLanes(a).map((v) => -v - 1n)); // as far apart as int16 allows
      const start = dist(a, b);
      let steps = 0;
      for (; steps < 1000 && dist(a, b) > 0n; steps++) {
        const e = B.pack16(lanes(rng, 8, rng.chance(10) ? 32767n : 2048n))[0]!;
        a = brain.step(a, e, s);
        b = brain.step(b, e, s);
      }
      expect(start).toBeGreaterThan(30000n);
      expect(dist(a, b)).toBe(0n); // the difference is forgotten exactly, not just up to rounding noise
      expect(steps).toBeLessThan(s === 1n ? 400 : 800);
    }
  });

  it("rejects leak shifts other than 1 and 2", () => {
    for (const s of [0n, 3n, 2n ** 255n]) expect(() => brain.step([0n, 0n], 0n, s)).toThrow(B.BrainError);
  });
});

describe("readout and NLMS", () => {
  const rng = new Rng("test/nlms");
  const randomHead = (): B.Word6 =>
    B.pack32(Array.from({ length: 43 }, () => rng.range(-(1n << 26n), 1n << 26n)), 6) as unknown as B.Word6;

  it("predict is the real dot product rounded once (|error| <= 1/2 ulp of Q24)", () => {
    for (let i = 0; i < 300; i++) {
      const w = randomHead();
      const x = word2(lanes(rng, 32, 32767n));
      const f = B.pack16(lanes(rng, 10, 32767n))[0]!;
      const wl = B.unpack32(w, 43).map((v) => Number(v) / Q24);
      const z = [...xLanes(x).map((v) => Number(v) / Q14), ...Array.from({ length: 10 }, (_, j) => Number(B.lane16(f, j)) / 4096), 1];
      const real = wl.reduce((acc, wi, k) => acc + wi * z[k]!, 0);
      expect(Math.abs(Number(B.predict(w, x, f)) - real * Q24)).toBeLessThanOrEqual(0.5 + 1e-3);
    }
  });

  it("update is the real NLMS pinball step rounded once per lane, then clipped to +-8", () => {
    for (let i = 0; i < 300; i++) {
      const w = randomHead();
      const x = word2(lanes(rng, 32, 16384n));
      const f = B.pack16(lanes(rng, 10, 8192n))[0]!;
      const y = rng.range(0n, 1n << 24n);
      const q = rng.range(0n, 1n << 24n);
      const eta = rng.pick([167772n, 335544n, 671089n, 1n << 24n]);
      const next = B.unpack32(B.update(w, x, f, y, q, eta), 43);
      const z = [...xLanes(x).map((v) => Number(v) / Q14), ...Array.from({ length: 10 }, (_, j) => Number(B.lane16(f, j)) / 4096), 1];
      const norm = 1 / 16 + z.reduce((acc, v) => acc + v * v, 0);
      const g = y < q ? -0.1 : 0.9;
      B.unpack32(w, 43).forEach((wi, k) => {
        const real = Math.max(-8, Math.min(8, Number(wi) / Q24 + (Number(eta) / Q24) * g * z[k]! / norm));
        expect(Math.abs(Number(next[k]!) - real * Q24)).toBeLessThanOrEqual(0.5 + 1e-3);
      });
    }
  });

  it("learns a calibrated q90: coverage of a stationary target converges to 0.9", () => {
    // y = 0.6 + 0.1 f0 - 0.05 f1 + noise, noise uniform in [0, 0.1]: the true q90 is 0.6 + 0.1 f0 - 0.05 f1 + 0.09
    const r = new Rng("test/calibration");
    let w = B.pack32(new Array(43).fill(0n), 6) as unknown as B.Word6;
    let v: B.Word2 = [0n, 0n];
    let covered = 0;
    let coveredLin = 0;
    let n = 0;
    const T = 6000;
    for (let t = 0; t < T; t++) {
      const x = word2(lanes(r, 32, 8192n));
      const f0 = r.range(-4096n, 4096n);
      const f1 = r.range(-4096n, 4096n);
      const f = B.pack16([f0, f1])[0]!;
      const y = BigInt(Math.round((0.6 + (0.1 * Number(f0)) / 4096 - (0.05 * Number(f1)) / 4096 + Number(r.below(1001n)) / 10000) * Q24));
      const q = B.predict(w, x, f);
      const ql = B.predictLin(v, f);
      if (t >= T - 2000) {
        n++;
        if (y <= q) covered++;
        if (y <= ql) coveredLin++;
      }
      w = B.update(w, x, f, y, q, 671089n) as unknown as B.Word6; // eta = 0.04
      v = B.updateLin(v, f, y, ql, 671089n) as unknown as B.Word2;
    }
    expect(Math.abs(covered / n - 0.9)).toBeLessThan(0.04);
    expect(Math.abs(coveredLin / n - 0.9)).toBeLessThan(0.04);
  }, 30_000); // 6,000 bigint NLMS steps: about 5 s on a loaded laptop

  it("keeps a frozen bias and the unused lanes bit for bit, and clips every live lane to +-8", () => {
    const w = B.pack32([...new Array(42).fill(1n << 30n), 99n << 24n], 6);
    w[5] = w[5]! | (0xdeadn << 200n);
    const frozen = B.update(w as unknown as B.Word6, [16384n, 0n], 0n, 1n << 24n, 0n, (1n << 24n) | B.FREEZE_BIAS);
    expect(B.lane32(frozen[5]!, 2)).toBe(99n << 24n);
    expect(frozen[5]! >> 96n).toBe(w[5]! >> 96n);
    B.unpack32(frozen, 42).forEach((v) => expect(v).toBe(B.WEIGHT_CLIP));
    const live = B.update(w as unknown as B.Word6, [16384n, 0n], 0n, 1n << 24n, 0n, 1n << 24n);
    expect(B.lane32(live[5]!, 2)).toBe(B.WEIGHT_CLIP);
    expect(live[5]! >> 96n).toBe(w[5]! >> 96n);
  });

  it("rejects eta above 1.0, with or without the freeze flag", () => {
    const w = B.pack32([], 6) as unknown as B.Word6;
    expect(() => B.update(w, [0n, 0n], 0n, 0n, 0n, (1n << 24n) + 1n)).toThrow(B.BrainError);
    expect(() => B.updateLin([0n, 0n], 0n, 0n, 0n, B.FREEZE_BIAS | (1n << 25n))).toThrow(B.BrainError);
    expect(() => B.update(w, [0n, 0n], 0n, 0n, 0n, (1n << 24n) | B.FREEZE_BIAS)).not.toThrow();
  });
});

describe("level features", () => {
  it("hits the edge cases named in the spec", () => {
    const W = B.WAD;
    expect(B.levelFeatures(0n)).toEqual([-8192n, 0n]);
    expect(B.levelFeatures(W)).toEqual([8192n, 32767n]); // u = 1: f1 = 2.0 fits Q12; f2 = 8.0 saturates
    expect(B.levelFeatures(W - B.FREE_MIN_WAD)).toEqual([8192n, 32767n]); // 1 - u = 2^-16
    expect(B.levelFeatures(W - (W >> 8n))[1]).toBe(16384n); // 1 - u = 2^-8: exactly 4.0
    expect(B.levelFeatures((W * 999n) / 1000n)).toEqual([8176n, 20410n]);
    expect(B.levelFeatures((W * 996n) / 1000n)).toEqual([8126n, 16314n]);
    expect(B.levelFeatures(2n ** 256n - 1n)).toEqual([8192n, 32767n]);
  });

  it("agrees with float64 to 1 ulp of Q12", () => {
    const rng = new Rng("test/features");
    for (let i = 0; i < 3000; i++) {
      const u = i % 2 ? rng.range(0n, B.WAD) : B.WAD - rng.range(0n, B.WAD / 1000n);
      const [f1, f2] = B.levelFeatures(u);
      const uf = Number(u) / 1e18;
      expect(Math.abs(Number(f1) - (4 * uf - 2) * 4096)).toBeLessThanOrEqual(0.5 + 1e-6);
      const f2real = Math.min(-0.5 * Math.log2(Math.max(1 - uf, 2 ** -16)) * 4096, 32767);
      expect(Math.abs(Number(f2) - f2real)).toBeLessThanOrEqual(1);
    }
  });

  it("log2Q24 is exact on powers of two and within 2^-22 elsewhere", () => {
    const rng = new Rng("test/log2");
    for (let n = 0n; n < 256n; n += 7n) expect(B.log2Q24(1n << n)).toBe(n << 24n);
    for (let i = 0; i < 2000; i++) {
      const v = rng.range(1n, 1n << 120n);
      const err = Number(B.log2Q24(v)) / Q24 - Math.log2(Number(v));
      expect(Math.abs(err)).toBeLessThan(2 ** -22);
    }
  });
});

describe("generator", () => {
  it("builds a valid 32-bit de Bruijn table", () => {
    const table = deBruijnTable();
    expect(new Set(table).size).toBe(32);
    for (let n = 0n; n < 32n; n++) expect(table[Number(((DEBRUIJN32 << n) & 0xffffffffn) >> 27n)]).toBe(n);
  });

  it("reproduces the committed ForesightBrain.sol and BrainSeed.sol byte for byte", () => {
    expect(generateBrain(SEED)).toBe(readFileSync(join(REPO_ROOT, "src/brain/ForesightBrain.sol"), "utf8"));
    expect(generateSeedFile(SEED)).toBe(readFileSync(join(REPO_ROOT, "src/brain/BrainSeed.sol"), "utf8"));
  });

  it("is deterministic and records the seed in the header and in seed()", () => {
    const other = keccak256(toBytes("another seed"));
    const a = generateBrain(other);
    expect(generateBrain(other)).toBe(a);
    expect(a.split("\n")[0]).toBe(`// GENERATED by gen/brain.ts --seed ${other} — DO NOT EDIT`);
    expect(a).toContain(`function seed() public pure returns (bytes32) {\n        return ${other};`);
    expect(a).not.toBe(generateBrain(SEED));
  });

  it("groups the units 4 to a function, each group inside one state word", () => {
    const groups = unitGroups(brain.reservoir);
    expect(groups.flat().sort((p, q) => p - q)).toEqual(Array.from({ length: 32 }, (_, i) => i));
    for (const g of groups) {
      expect(g).toHaveLength(4);
      expect(new Set(g.map((r) => r >> 4)).size).toBe(1);
    }
  });
});

describe("vectors", () => {
  it("the committed test/vectors/brain files are exactly the twin's output (>= 2,000 cases)", () => {
    const files = buildVectors(SEED);
    let total = 0;
    for (const [name, file] of Object.entries(files)) {
      expect(readFileSync(join(VECTOR_DIR, name), "utf8")).toBe(serialize(file));
      if ("count" in file) total += file.count;
    }
    expect(total).toBeGreaterThanOrEqual(2000);
  });
});
