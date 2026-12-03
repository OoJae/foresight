// FR-level twin (spec-v1.2 3.4, 10): hop C's TrainStep recomputed from its inputs, and what the logs carry of them.
//
// A TrainStep log is TrainStep(uint64 indexed tick, uint8 labels, bytes32 weightsHash): the tick, the number of labels
// trained on and keccak256(abi.encode(W)) after the step. That is NOT enough to recompute a step from FR's logs alone.
// Hop C of tick T runs, for each market m whose label matured in hop B of T, in slot order,
//   q = predict(W, x_m, f_m);  W <- update(W, x_m, f_m, y_m << 9, q, eta | freeze)
// (and the same NLMS on V for the LIN head, which no logged hash covers). Of its inputs:
//   - f_m (f1..f5 and f9: `committed & FEAT_MASK`) and y_m (Q15, y / (1e18 / 2^15), exact) are in the Scored(T, m) log
//     of the same hop B: logged;
//   - eta and the freeze flag are configuration (ModelParams.etaQ24, hashed into ConfigLocked.modelParamsHash;
//     F_FREEZE_BIAS, set by freezeTwin or an InitState with freezeBias);
//   - W before the step is logged only as a hash (the previous TrainStep, StateInitialized or TwinFrozen), so it has to
//     be carried forward from a known W (the deployment's w0, or an InitState file's w), step by step;
//   - x_m, the reservoir state committed with the label at tick T - H (ring words 0 and 1 of the market's ring slot),
//     is in no event. It is a function of every Morpho and Aave event the instance saw (one reservoir step per event
//     and per tick), so outside the full twin it can only be read from storage, in the ring slot (T - H) mod (H + 1),
//     which holds it until hop A of tick T + 1 overwrites it.
// `recomputeTrainStep` is the step given W and x from storage; `TrainChain` carries W from w0 and checks every
// TrainStep's label count and weightsHash against the recomputation from the Scored logs and the ring's x.
import * as B from "./brain.ts";
import * as Q from "./frq.ts";
import { EV, FR, weightsHash, type Emitted, type ForesightReactiveTwin } from "./fr.ts";

/** One hop-C input: the label's market slot, its committed reservoir state, features and outcome. */
export interface TrainInput {
  slot: number;
  /** Ring words 0 and 1 of the commitment (storage; in no event). */
  x: B.Word2;
  /** f1..f5 and f9 (`committed & FEAT_MASK`, from Scored). */
  f: bigint;
  /** The label, Q15 in [0, 2^15] (from Scored). */
  yQ15: bigint;
}

export interface ScoredLog {
  tick: bigint;
  slot: number;
  kind: number;
  yQ15: bigint;
  committed: bigint;
  covered: boolean;
}

export interface TrainStepLog {
  tick: bigint;
  labels: number;
  weightsHash: bigint;
}

/** Scored(uint64 indexed tick, uint8 indexed slot, uint8 kind, uint64 y, uint256 committed, bool covered). */
export function decodeScored(e: Emitted): ScoredLog {
  if (e.topics[0] !== EV.Scored) throw new Error("not a Scored log");
  const yWad = e.data[1]!;
  if (yWad % Q.WAD_PER_Q15 !== 0n) throw new Error(`Scored y ${yWad} is not a Q15 label`);
  return {
    tick: e.topics[1]!,
    slot: Number(e.topics[2]!),
    kind: Number(e.data[0]!),
    yQ15: yWad / Q.WAD_PER_Q15,
    committed: e.data[2]!,
    covered: e.data[3] === 1n,
  };
}

/** TrainStep(uint64 indexed tick, uint8 labels, bytes32 weightsHash). */
export function decodeTrainStep(e: Emitted): TrainStepLog {
  if (e.topics[0] !== EV.TrainStep) throw new Error("not a TrainStep log");
  return { tick: e.topics[1]!, labels: Number(e.data[0]!), weightsHash: e.data[1]! };
}

/**
 * Hop C's W update on one tick (ForesightTick hop C, the ESN head only): the inputs in slot order, each
 * q = predict(W, x, f), W <- update(W, x, f, y << 9, q, eta | freeze). Returns W after, the label count and
 * keccak256(abi.encode(W)), the three things a TrainStep log can be checked against.
 */
export function recomputeTrainStep(
  brain: B.Brain,
  W: readonly bigint[],
  inputs: readonly TrainInput[],
  etaQ24: bigint,
  freezeBias: boolean,
): { W: bigint[]; labels: number; weightsHash: bigint } {
  const eta = etaQ24 | (freezeBias ? FR.FREEZE_BIAS : 0n);
  let w = [...W] as unknown as B.Word6;
  const sorted = [...inputs].sort((a, b) => a.slot - b.slot);
  for (const t of sorted) {
    const y = t.yQ15 << 9n;
    const q = brain.predict(w, t.x, t.f);
    w = brain.update(w, t.x, t.f, y, q, eta) as unknown as B.Word6;
  }
  return { W: [...w], labels: sorted.length, weightsHash: weightsHash(w) };
}

/** The hop-C inputs of tick T: the Scored logs of T (f, y) with each market's x read from the instance's ring. */
export function trainInputs(scored: readonly ScoredLog[], fr: ForesightReactiveTwin, T: bigint): TrainInput[] {
  const c = fr.s.core;
  const idx = Number((T - BigInt(c.H)) % BigInt(c.ringLen));
  return scored.map((sc) => {
    const slot = fr.s.mk[sc.slot]!.ring[idx]!;
    return { slot: sc.slot, x: [slot[0]!, slot[1]!], f: sc.committed & FR.FEAT_MASK, yQ15: sc.yQ15 };
  });
}

/**
 * Carries W from a known start (the deployment's w0 or an InitState's w) through every TrainStep of a MODEL instance,
 * recomputing each from the same driver step's Scored logs and the ring's x, and records any step whose label count
 * or weightsHash differs from the log.
 */
export class TrainChain {
  W: bigint[];
  steps = 0;
  mismatches: { tick: bigint; log: TrainStepLog; labels: number; weightsHash: bigint }[] = [];
  constructor(
    readonly brain: B.Brain,
    w0: readonly bigint[],
    readonly etaQ24: bigint,
    readonly freezeBias = false,
  ) {
    this.W = [...w0];
  }

  /** One driver step's logs of the instance (in emission order) and the instance right after that step. */
  onEvents(events: readonly Emitted[], fr: ForesightReactiveTwin): void {
    for (const e of events) {
      if (e.topics[0] !== EV.TrainStep) continue;
      const log = decodeTrainStep(e);
      const scored = events.filter((x) => x.topics[0] === EV.Scored && x.topics[1] === log.tick).map(decodeScored);
      const r = recomputeTrainStep(this.brain, this.W, trainInputs(scored, fr, log.tick), this.etaQ24, this.freezeBias);
      this.steps++;
      if (r.labels !== log.labels || r.weightsHash !== log.weightsHash) {
        this.mismatches.push({ tick: log.tick, log, labels: r.labels, weightsHash: r.weightsHash });
      }
      this.W = r.W;
    }
  }
}
