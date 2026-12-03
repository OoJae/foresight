// FR-level twin (spec-v1.2 10; build plan P3): the integer kernels of Q.sol and ForesightScore (against references
// that do not share their code), D43's wide lanes and D44's scores (on by default), the ConfigLocked hashes of the
// committed warm-start files, the Foundry storage dumps of july-train word for word (ticks 0-200 line by line, and the
// chain hash up to tick 1280, past the first D43/D44 difference at tick 1265, in both modes: reports/twin/
// foundry-trace-julytrain-d44.json from the D44 core, foundry-trace-julytrain.json from 612bb0c), every TrainStep up to
// tick 1280 recomputed from its Scored logs and the ring's x (twin/frTrain.ts), the three instances' model-path event
// chains at ticks 200, 1000 and 1280 against test/twin/FRTraceEvents.t.sol's
// (reports/twin/foundry-events-julytrain-d44.json), and a deterministic trace hash.
// With FR_TWIN_FULL=1: the whole july-train replay in both modes, which must give every hash and summary.json field of
// that mode's make warmstart (D44: reports/warmstart; D43: reports/twin/d43-612bb0c), every Foundry dump line and (D44)
// Foundry's event chains over the whole window and the install.
// Run: npx vitest run test/ts/fr.test.ts; the full replays: FR_TWIN_FULL=1 npx vitest run test/ts/fr.test.ts
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { keccak256, toBytes } from "viem";
import { describe, expect, it } from "vitest";

import * as B from "../../twin/brain.ts";
import { Rng } from "../../twin/vectors.ts";
import * as Q from "../../twin/frq.ts";
import {
  EV,
  FR,
  ForesightReactiveTwin,
  commitBaseline,
  commitWord,
  decodeInitState,
  encodeInitState,
  modelHashOf,
  stateHashOf,
  type Params,
} from "../../twin/fr.ts";
import { TrainChain, decodeScored, recomputeTrainStep } from "../../twin/frTrain.ts";
import {
  EVENT_CHECKPOINT_TICKS,
  INSTANCES,
  LineChain,
  MODEL_EVENTS,
  REPO_ROOT,
  brainSeed,
  checkMode,
  deployment,
  installAndLock,
  labInstance,
  lineHash,
  paramsHashes,
  prepareInMemory,
  replayWarmStart,
  type DumpFixture,
  type EventFixture,
  type ModeCheck,
} from "../../twin/warmStart.ts";
import { scheduleHash, type EncodedTape } from "../../tape/encode_frames.ts";

const json = (p: string) => JSON.parse(readFileSync(join(REPO_ROOT, p), "utf8"));
const Q24 = 1n << 24n;

/** floor(ln(1 + x48 / 2^48) * 2^24) to 200 bits: 2 atanh(t), t = x / (2 + x), exact rational t, the odd series. */
function ln1pRef(x48: bigint): bigint {
  const P = 1n << 200n;
  const t = (x48 * P) / ((1n << 49n) + x48); // |t| <= 1/3
  const t2 = (t * t) / P;
  let term = t;
  let sum = 0n;
  for (let k = 1n; term !== 0n; k += 2n) {
    sum += term / k;
    term = (term * t2) / P;
  }
  const v = 2n * sum * Q24; // ln * 2^24 * P
  return v >= 0n ? v / P : -((-v + P - 1n) / P);
}

/** v / 2^s rounded half to even, by rational comparison (independent of the shift-based kernels). */
function halfEvenRef(n: bigint, d: bigint): bigint {
  const fl = n >= 0n ? n / d : -((-n + d - 1n) / d);
  const r2 = 2n * (n - fl * d);
  return r2 > d || (r2 === d && fl % 2n !== 0n) ? fl + 1n : fl;
}

describe("Q kernels (twin/frq.ts, src/reactive/lib/Q.sol and ForesightScore with D44)", () => {
  const rng = new Rng("fr.test.ts");

  it("rshift, div and udivHE round half to even, as a rational reference does", () => {
    for (let i = 0; i < 3000; i++) {
      const v = rng.range(-(1n << 120n), 1n << 120n);
      const s = Number(rng.range(0n, 80n));
      expect(Q.rshift(v, s)).toBe(s === 0 ? v : halfEvenRef(v, 1n << BigInt(s)));
      const d = rng.range(1n, 1n << 70n);
      expect(Q.div(v, d)).toBe(halfEvenRef(v, d));
      expect(Q.div(v, d)).toBe(B.divHalfEven(v, d));
      const n = v < 0n ? -v : v;
      expect(Q.udivHE(n, d)).toBe(halfEvenRef(n, d));
    }
    // ties go to even
    expect(Q.rshift(3n, 1)).toBe(2n);
    expect(Q.rshift(5n, 1)).toBe(2n);
    expect(Q.rshift(-3n, 1)).toBe(-2n);
    expect(Q.udivHE(5n, 2n)).toBe(2n);
    expect(Q.udivHE(7n, 2n)).toBe(4n);
  });

  it("expNegQ24 equals the integer algorithm on test/vectors/q/expneg.json, within 1 ulp of the reference", () => {
    const v = json("test/vectors/q/expneg.json");
    expect(v.n).toBe(10_000);
    for (let i = 0; i < v.n; i++) {
      const got = Q.expNegQ24(BigInt(v.x[i]));
      expect(got).toBe(BigInt(v.want[i]));
      const refE18 = BigInt(v.refE18[i]);
      const d = got * 10n ** 18n - refE18;
      expect(d < 0n ? -d : d).toBeLessThanOrEqual(10n ** 18n);
    }
    expect(Q.expNegQ24(0n)).toBe(Q24);
    expect(Q.expNegQ24(285_212_672n)).toBe(0n);
  });

  it("ln1pQ24 is the floor of ln(1 + x) or one ulp below it on the e-process range |x| <= 1/2", () => {
    for (let i = 0; i < 2000; i++) {
      const x = rng.range(-(1n << 47n), 1n << 47n);
      const want = ln1pRef(x);
      const got = Q.ln1pQ24(x);
      expect(got <= want && got >= want - 1n, `x48 ${x}: got ${got}, floor ${want}`).toBe(true);
    }
    expect(Q.ln1pQ24(0n)).toBe(0n);
  });

  it("D43 lanes: q15Wide keeps values above 1 up to 65,535, storeWad cuts to 1e18, q15Clamped to 2^15", () => {
    expect(Q.q15Wide((3n * Q24) / 2n)).toBe(49_152n);
    expect(Q.q15Wide(3n * Q24)).toBe(65_535n);
    expect(Q.q15Wide(-1n)).toBe(0n);
    expect(Q.q15Clamped((3n * Q24) / 2n)).toBe(32_768n);
    expect(Q.q15Clamped(Q24 - 1n)).toBe(32_768n); // half to even rounds up to 2^15
    expect(Q.storeWad(49_152n)).toBe(10n ** 18n);
    expect(Q.storeWad(16_384n)).toBe(5n * 10n ** 17n);
    // D44's scored value (switch): min(lane, 2^15); off, the lane as committed.
    expect(Q.scored(49_152n, true)).toBe(32_768n);
    expect(Q.scored(49_152n, false)).toBe(49_152n);
    expect(Q.scored(20_000n, true)).toBe(20_000n);
  });

  it("D44 is the twin's default (scores on min(lane, 2^15), q*_FRZ on the wide grid); D43 stays selectable", () => {
    expect(Q.D44_DEFAULT).toEqual({ scoreCap: true, frzWide: true });
    const brain = B.makeBrain(brainSeed());
    const d = deployment(FR.MODE_MODEL, 1);
    expect(new ForesightReactiveTwin(d, 1n, brain).d44).toEqual(Q.D44_ON);
    expect(new ForesightReactiveTwin(d, 1n, brain, { d44: Q.D43 }).d44).toEqual(Q.D43);
  });

  it("loss10 and ACI: exact pinball loss, theta clamped to [-0.2, 0.3] with the hit counted", () => {
    expect(Q.loss10(100n, 40n)).toBe(540n);
    expect(Q.loss10(40n, 100n)).toBe(60n);
    expect(Q.aci(0n, 4194n, true)).toEqual([Q.rshift(4194n * (Q24 - 1_677_722n), 24), 0]);
    expect(Q.aci(0n, 4194n, false)).toEqual([Q.rshift(-4194n * 1_677_722n, 24), 0]);
    expect(Q.aci(5_033_165n, Q24, true)).toEqual([5_033_165n, 1]);
    expect(Q.aci(-3_355_443n, Q24, false)).toEqual([-3_355_443n, 1]);
  });

  it("Hedge: max log-weight exactly 0 with weight 32,768; equal losses or beta 0 leave the book unchanged", () => {
    expect(Q.hedgeRebuildCache(0n)).toBe(Q.HEDGE_INIT);
    expect(Q.hedgeStep(Q.HEDGE_INIT, [7n, 7n, 7n, 7n, 7n], 207_126n)).toBe(Q.HEDGE_INIT);
    expect(Q.hedgeStep(Q.HEDGE_INIT, [1n, 900n, 50_000n, 3n, 77n], 0n)).toBe(Q.HEDGE_INIT);
    let hx = Q.HEDGE_INIT;
    const cum = [0n, 0n, 0n, 0n, 0n];
    for (let k = 0; k < 400; k++) {
      // committed lanes above 2^15 (D43) give losses up to 9 * 2^15 and 65,535
      const ls = Array.from({ length: 5 }, () => rng.range(0n, 9n * 32_768n));
      ls.forEach((l, i) => (cum[i]! += l));
      hx = Q.hedgeStep(hx, ls, 207_126n);
      const v = [0, 1, 2, 3, 4].map((i) => Q.lane32(hx, i));
      const m = [0, 1, 2, 3, 4].map((i) => Q.ux(hx, 160 + 16 * i, 16));
      expect(v.reduce((a, b) => (a > b ? a : b))).toBe(0n);
      v.forEach((vi, i) => {
        expect(vi <= 0n).toBe(true);
        expect(m[i]).toBe(vi === 0n ? 32_768n : Q.rshift(Q.expNegQ24(-vi), 9));
      });
    }
  });

  it("mixQ15 on the wide grid (D43): experts above 1 stay above 1; the uniform book is the rounded mean", () => {
    const w2 = (q: bigint[]) => (q[0]! << 208n) | (q[1]! << 80n) | (q[2]! << 96n) | (q[3]! << 144n) | (q[4]! << 224n);
    expect(Q.mixQ15(Q.HEDGE_INIT, w2([40_000n, 40_000n, 40_000n, 40_000n, 40_000n]), 0n)).toBe(40_000n);
    expect(Q.mixQ15(Q.HEDGE_INIT, w2([65_535n, 65_535n, 65_535n, 65_535n, 65_535n]), Q24)).toBe(65_535n);
    const qs = [30_000n, 31_000n, 36_000n, 29_500n, 33_333n];
    const sum = qs.reduce((a, b) => a + b);
    expect(Q.mixQ15(Q.HEDGE_INIT, w2(qs), 0n)).toBe(Q.q15Wide(Q.udivHE(sum << 9n, 5n)));
    // an all-zero cache is read as uniform
    expect(Q.mixQ15(0n, w2(qs), 0n)).toBe(Q.q15Wide(Q.udivHE(sum << 9n, 5n)));
  });

  it("commitWord and commitBaseline put the lanes where spec 7.2 says, on the wide grid", () => {
    const uT = (95n * Q24) / 100n;
    const tw = Q.put(Q.put(Q.put(0n, 24, 24, 3_000_000n), 120, 24, 5_033_165n), 72, 24, -1_000_000n);
    const w2 = commitWord(0n, uT, (11n * Q24) / 10n, Q24 / 2n, tw, Q.HEDGE_INIT);
    expect(Q.ux(w2, 208, 16)).toBe(Q.q15Wide(uT + 3_000_000n)); // CP1 above 1
    expect(Q.ux(w2, 208, 16) > 32_768n).toBe(true);
    expect(Q.ux(w2, 96, 16)).toBe(Q.q15Wide(uT + 5_033_165n)); // CP3
    expect(Q.ux(w2, 144, 16)).toBe(Q.q15Wide((11n * Q24) / 10n)); // ESN above 1
    expect(Q.lane16(w2, 15)).toBe(Q.rshift(-1_000_000n, 9)); // theta_FRZ at commit
    const p: Params = { eta: 0n, linEta: 0n, gModel: 0n, gLin: 0n, gCp: 0n, gFrz: 0n, handA: 2n * Q24, handB: 0n };
    const wb = commitBaseline(uT, tw, 0n, p);
    expect(Q.ux(wb, 192, 16)).toBe(Q.ux(wb, 208, 16));
    expect(Q.ux(wb, 208, 16)).toBe(Q.q15Wide(uT + 3_000_000n));
  });

  it("e-process lane: lambda in [0, 1/2], A >= 1, a step loses at most ln(1/2) (2 ulps of floors)", () => {
    const LN_HALF_Q24 = -11_629_080n;
    let lane = Q.LANE_INIT;
    for (let k = 0; k < 3000; k++) {
      const den = rng.range(1n, 9n * 65_535n * 3n);
      const num = rng.range(-den, den);
      const before = Q.sx(lane, 0, 48);
      const [next, logE] = Q.eprocessLane(lane, num, den);
      lane = next;
      expect(Q.sx(lane, 0, 48)).toBe(logE);
      expect(logE - before >= LN_HALF_Q24 - 2n).toBe(true);
      const lam = Q.ux(lane, 48, 24);
      expect(lam >= 0n && lam <= 1n << 23n).toBe(true);
      expect(Q.ux(lane, 72, 56) >= Q24).toBe(true);
    }
  });

  it("InitState ABI encoding: the committed fr-lab file decodes and re-encodes to its own bytes and hashes", () => {
    const file = json("reports/warmstart/fr-lab.initstate.json");
    const h = (file.initState as string).slice(2);
    const words = Array.from({ length: h.length / 64 }, (_, i) => BigInt("0x" + h.slice(64 * i, 64 * i + 64)));
    // 22 head words, theta [4][7] (28), hedge (4), aave, freezeBias, hasBoard, board (11)
    expect(words.length).toBe(68);
    const st = decodeInitState(words);
    expect(st.theta[0]![1]).toBe(181_660n); // M1 theta_CP1 (summary.json)
    expect(st.theta[2]![6]).toBe(-7478n); // L theta_ENS, a negative int32 lane
    expect(encodeInitState(st).map(Q.u256)).toEqual(words);
    expect(`0x${stateHashOf(st).toString(16).padStart(64, "0")}`).toBe(file.stateHash);
    expect(`0x${modelHashOf(st).toString(16).padStart(64, "0")}`).toBe(file.modelHash);
  });
});

const hexWords = (h: string): bigint[] =>
  Array.from({ length: (h.length - 2) / 64 }, (_, i) => BigInt("0x" + h.slice(2 + 64 * i, 66 + 64 * i)));

describe("the committed warm-start files (reports/warmstart, D44): StateInitialized and ConfigLocked", () => {
  it("installed as WarmStart.t.sol does (setKind(3, true), initState, lockConfig), each gives hashes.json's hashes", () => {
    const h = json("reports/warmstart/hashes.json");
    const summary = json("reports/warmstart/summary.json");
    const ph = paramsHashes();
    expect(ph.tierParamsHash).toBe(h.tierParamsHash);
    expect(ph.modelParamsHash).toBe(h.modelParamsHash);
    expect(brainSeed().toLowerCase()).toBe(h.seed);
    const brain = B.makeBrain(brainSeed());
    const marketIds = ["M1", "M2", "L"].map((r) => BigInt(summary.frLab.markets[r].marketId));
    INSTANCES.forEach((inst, i) => {
      const st = decodeInitState(hexWords(json(`reports/warmstart/${inst.name}.initstate.json`).initState));
      const r = installAndLock(labInstance(i, BigInt(h.tapeId), marketIds, brain), st);
      const want = h[inst.key];
      const si = { stateHash: want.stateHash, modelHash: want.modelHash, weightsHash: want.weightsHash };
      expect(r.stateInitialized, inst.key).toEqual(si);
      expect(r.configLocked, inst.key).toEqual(want.configLocked);
      expect(r.fixedPoint, inst.key).toBe(st.hasBoard ? true : null);
    });
  });
});

describe("FR twin against the Foundry warm start: july-train to tick 1280, both modes", () => {
  let tape: EncodedTape;
  const hashes = json("reports/warmstart/hashes.json");
  const fx44 = json("reports/twin/foundry-trace-julytrain-d44.json") as DumpFixture;
  const fx43 = json("reports/twin/foundry-trace-julytrain.json") as DumpFixture;
  const fxEv = json("reports/twin/foundry-events-julytrain-d44.json") as EventFixture;
  const CP = 1280;

  it("prepares july-train exactly as make warmstart (tapeHash, schedule hash, tape id)", () => {
    tape = prepareInMemory();
    expect(tape.open.tapeHash).toBe(hashes.tapeHash);
    expect(scheduleHash(tape)).toBe(hashes.tapeScheduleHash);
    expect(tape.open.tapeId).toBe(hashes.tapeId);
    expect(tape.ticks.length).toBe(hashes.ticks);
  }, 30_000);

  it("D44 (default): every storage word after every tick equals the D44 Foundry dump; every TrainStep recomputes", () => {
    const cp = fx44.checkpoints!.find((c) => c.toTick === CP)!;
    const chain = new LineChain();
    const lines: string[] = [];
    const d = deployment(FR.MODE_MODEL, 1);
    const train = new TrainChain(B.makeBrain(brainSeed()), d.w0, d.model.etaQ24);
    const evAt = new Map<number, { step: number; chains: { events: number; hash: string }[] }>();
    replayWarmStart(tape, {
      dump: (l) => {
        chain.add(l);
        if (lines.length < fx44.window.lines) lines.push(l);
      },
      stopAfterTick: BigInt(CP),
      onEvents: (k, evs, fr) => k === 0 && train.onEvents(evs, fr),
      onEventStep: (step, tick, chains) => {
        if (EVENT_CHECKPOINT_TICKS.includes(tick)) {
          evAt.set(tick, { step, chains: chains.map((c) => ({ events: c.n, hash: c.hash })) });
        }
      },
    });
    // The model-path event chains (FRTraceEvents.t.sol) at every committed checkpoint up to CP: 200, 1000 and 1280.
    const evCps = fxEv.checkpoints.filter((c) => c.tick <= CP);
    expect(evCps.map((c) => c.tick)).toEqual([200, 1000, 1280]);
    for (const c of evCps) {
      const got = evAt.get(c.tick)!;
      expect(got.step, `driver steps at tick ${c.tick}`).toBe(c.step);
      INSTANCES.forEach((inst, k) => {
        const where = `${inst.key} at tick ${c.tick}: run npx tsx twin/warmStart.ts --events-diff <checkpoints.jsonl>`;
        expect(got.chains[k], where).toEqual(c.instances[inst.key]);
      });
    }
    lines.forEach((l, i) => {
      const at = JSON.parse(l);
      const where = `tick ${at.tick}, instance ${at.fr}: run npx tsx twin/warmStart.ts --diff <dump>`;
      expect(lineHash(l), where).toBe(fx44.window.lineHashes[i]);
    });
    expect(chain.n).toBe(cp.lines);
    expect(chain.hash, "run npx tsx twin/warmStart.ts --diff <D44 dump>").toBe(cp.chainHash);
    // TrainStep: W carried from w0, each step from its Scored logs (f, y) and the ring's x (in no event).
    expect(train.steps).toBe(CP - 8);
    expect(train.mismatches).toEqual([]);
  }, 30_000);

  it("D43 (612bb0c): the same replay gives 612bb0c's Foundry dump, which differs from D44's from tick 1265", () => {
    const cp = fx43.checkpoints!.find((c) => c.toTick === CP)!;
    expect(fx43.window.lineHashes).toEqual(fx44.window.lineHashes); // no lane above 1 is scored before tick 200
    expect(cp.chainHash).not.toBe(fx44.checkpoints!.find((c) => c.toTick === CP)!.chainHash);
    const chain = new LineChain();
    replayWarmStart(tape, { d44: Q.D43, dump: (l) => chain.add(l), stopAfterTick: BigInt(CP) });
    expect(chain.n).toBe(cp.lines);
    expect(chain.hash, "run npx tsx twin/warmStart.ts --d43 --diff <612bb0c dump>").toBe(cp.chainHash);
  }, 30_000);

  it("the event list: each model-path signature hashes to the twin's topic0 and to the Foundry fixture's", () => {
    expect(fxEv.events.map((x) => x.name)).toEqual(MODEL_EVENTS.map((x) => x.name));
    MODEL_EVENTS.forEach((x, i) => {
      const t0 = keccak256(toBytes(x.signature));
      expect(BigInt(t0), x.name).toBe(EV[x.name]);
      expect(fxEv.events[i]!.topic0, x.name).toBe(t0);
      expect(fxEv.events[i]!.signature, x.name).toBe(x.signature);
    });
    // Foundry's integrity: no handler failed and no model-path log after the window, on any instance.
    for (const x of Object.values(fxEv.instances)) {
      expect(x.reactFailed).toBe(0);
      expect(x.afterWindow).toBe(0);
    }
  });

  it("recomputeTrainStep: no label leaves W as it was, one label moves it; Scored y must be a Q15 label", () => {
    const d = deployment(FR.MODE_MODEL, 1);
    const brain = B.makeBrain(brainSeed());
    const none = recomputeTrainStep(brain, d.w0, [], d.model.etaQ24, false);
    expect(none.W).toEqual(d.w0);
    expect(none.labels).toBe(0);
    const x: B.Word2 = [0x1234n << 64n, 0x5678n << 128n];
    const one = recomputeTrainStep(brain, d.w0, [{ slot: 1, x, f: 0x0400n, yQ15: 30_000n }], d.model.etaQ24, false);
    expect(one.labels).toBe(1);
    expect(one.W).not.toEqual(d.w0);
    // decodeScored refuses a y that is not a Q15 label
    const bad = { topics: [EV.Scored, 9n, 0n], data: [1n, 1n, 0n, 1n] };
    expect(() => decodeScored(bad)).toThrow(/not a Q15 label/);
  });

  it("gives a deterministic trace hash (keccak chain over the emitted logs)", () => {
    const TRACE_0_200 = {
      frLab: "0x4d028d98644858c32e8e77703a39906398e535fc4b8348e966e3fd9b39511e56",
      frBase: "0x25b85cfd4804c01f1c9ad3c8d3e506033aaa9db5c7feb1e6eddea57b982465d8",
      frE: "0x25b85cfd4804c01f1c9ad3c8d3e506033aaa9db5c7feb1e6eddea57b982465d8",
    } as Record<string, string>;
    const a = replayWarmStart(tape, { stopAfterTick: 200n });
    const b = replayWarmStart(tape, { stopAfterTick: 200n });
    for (let k = 0; k < 3; k++) {
      expect(a.instances[k]!.traceHash).toBe(b.instances[k]!.traceHash);
      expect(a.instances[k]!.traceHash).toBe(TRACE_0_200[a.instances[k]!.key]);
    }
    expect(a.instances[0]!.scored).toBe(576);
    expect(a.instances[0]!.trainSteps).toBe(192);
  }, 30_000);
});

describe.runIf(process.env.FR_TWIN_FULL === "1")("FR_TWIN_FULL=1: the whole july-train warm start, both modes", () => {
  let tape: EncodedTape;
  const FR_LAB = {
    d44: { stateHash: "0xcb9141ae63eed4796ff8d8e362d1c11b5c1abffdffed81b038c2908ba55815ec" },
    d43: { stateHash: "0x2b86cb5099d87b6c43bb8b8db0f280891d207a9958e67eb4c1b1668740b1be43" },
  };
  const expectAllEqual = (c: ModeCheck) => {
    for (const [k, v] of Object.entries(c.top)) expect(v.equal, `${c.mode} ${k}`).toBe(true);
    for (const [key, x] of Object.entries(c.instances)) {
      const at = `${c.mode} ${key}`;
      expect(x.stateHash.equal, `${at} stateHash`).toBe(true);
      expect(x.modelHash.equal, `${at} modelHash`).toBe(true);
      expect(x.weightsHash.equal, `${at} weightsHash`).toBe(true);
      expect(x.initStateBytes.equal, `${at} InitState bytes`).toBe(true);
      for (const [k, v] of Object.entries(x.stateInitialized)) {
        expect(v.equal, `${at} StateInitialized.${k}`).toBe(true);
      }
      expect(x.configLocked.tierParamsHash.equal, `${at} ConfigLocked`).toBe(true);
      expect(x.configLocked.modelParamsHash.equal, `${at} ConfigLocked`).toBe(true);
      expect(x.configLocked.stateHash.equal, `${at} ConfigLocked`).toBe(true);
      expect(x.summary.differing, `${at} summary.json`).toEqual([]);
      expect(x.summary.notTwinned.sort(), `${at} summary.json`).toEqual(["pokes", "publishes"]);
    }
    expect(c.foundryTrace!.lines.equal, `${c.mode} Foundry dump lines`).toBe(true);
    expect(c.foundryTrace!.chainHash.equal, `${c.mode} Foundry dump chain`).toBe(true);
    // The event chains: compared in D44 (FRTraceEvents.t.sol ran on the D44 core); no D43 fixture.
    if (c.mode === "d44") {
      expect(c.foundryEvents, "d44 events fixture").not.toBeNull();
      for (const [key, x] of Object.entries(c.instances)) {
        const v = x.foundryEvents!;
        const at = `${c.mode} ${key} events`;
        expect(v.window.events.equal, `${at} window count`).toBe(true);
        expect(v.window.hash.equal, `${at} window chain`).toBe(true);
        expect(v.window.counts.equal, `${at} counts`).toBe(true);
        expect(v.install.events.equal, `${at} install count`).toBe(true);
        expect(v.install.hash.equal, `${at} install chain`).toBe(true);
        expect(v.notFolded.twin, `${at}: the twin emits nothing off the model path in the window`).toBe(0);
      }
    } else {
      expect(c.foundryEvents).toBeNull();
    }
    expect(c.allEqual).toBe(true);
  };

  it("prepares july-train", () => {
    tape = prepareInMemory();
  }, 30_000);

  it("D44 (default): every hash, summary.json field and D44 Foundry dump line of make warmstart; every TrainStep", () => {
    const d = deployment(FR.MODE_MODEL, 1);
    const train = new TrainChain(B.makeBrain(brainSeed()), d.w0, d.model.etaQ24);
    const c = checkMode(tape, "d44", { onEvents: (k, evs, fr) => k === 0 && train.onEvents(evs, fr) });
    expectAllEqual(c);
    expect(c.instances.frLab!.stateHash.twin).toBe(FR_LAB.d44.stateHash);
    expect(train.steps).toBe(5392);
    expect(train.mismatches).toEqual([]);
  }, 180_000);

  it("D43: every hash, summary.json field and Foundry dump line of make warmstart as committed at 612bb0c", () => {
    const c = checkMode(tape, "d43");
    expectAllEqual(c);
    expect(c.instances.frLab!.stateHash.twin).toBe(FR_LAB.d43.stateHash);
  }, 180_000);
});
