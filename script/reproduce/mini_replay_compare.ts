// Compares FR-LAB's decoded-event traces (O4's acceptance test, spec-v1.2 5.5): the on-chain one
// (reports/mini-replay/onchain-trace.jsonl, script/reproduce/mini_onchain_clock.ts) against a Foundry one (the
// fr-lab-trace.jsonl of `make mini`, or of a replay of test/integration/MiniOnchainReplay.t.sol). Both are hashed with
// MiniRehearsal.t.sol:983-989's rule (ConfigLocked excluded; AckReceived's landedAtMs and latencyBlocks left out), in
// full and on the model path alone (Committed, EnsembleStep, Scored, TierChanged, TrainStep, TickContinue, LabelDropped,
// IntegrityStrike, MirrorDrift, ReorgSuspected, LearnLost). For each it reports the hashes, whether they are equal, and
// the first differing event (index, tick, event, both payloads) with how far the two agree.
//
// Usage: npx tsx script/reproduce/mini_replay_compare.ts <onchain-trace.jsonl> <foundry-trace.jsonl> [--json <out>]

import { readFileSync, writeFileSync } from "node:fs";
import type { Hex } from "viem";

import { EVENT_NAMES, MODEL_PATH, TOPICS, chain, traceData } from "./mini_onchain_clock.ts";

interface Ev {
  topics: Hex[];
  data: Hex;
  tick?: number;
  block?: number;
}

const ZERO = ("0x" + "00".repeat(32)) as Hex;

function load(path: string): Ev[] {
  return readFileSync(path, "utf8")
    .split("\n")
    .filter((l) => l.trim().length)
    .map((l) => JSON.parse(l))
    .filter((e) => e.topics[0] !== TOPICS.configLocked);
}

/** The tick an event belongs to: topic1 for the tick-indexed events, else the last one seen. */
function ticks(evs: Ev[]): number[] {
  let t = 0;
  const TICKED = new Set(["Committed", "EnsembleStep", "Scored", "TrainStep", "TickContinue", "LabelDropped", "IntegrityStrike", "MirrorDrift", "LearnLost"]);
  return evs.map((e) => {
    const n = EVENT_NAMES[e.topics[0]];
    if (n && TICKED.has(n)) t = Number(BigInt(e.topics[1]));
    return e.tick ?? t;
  });
}

function same(a: Ev, b: Ev): boolean {
  const t0 = a.topics[0];
  return (
    a.topics.length === b.topics.length &&
    a.topics.every((x, i) => x.toLowerCase() === b.topics[i].toLowerCase()) &&
    traceData(t0, a.data).toLowerCase() === traceData(b.topics[0], b.data).toLowerCase()
  );
}

function compare(a: Ev[], b: Ev[], filter: (e: Ev) => boolean) {
  const A = a.filter(filter);
  const B = b.filter(filter);
  const tA = ticks(A);
  const tB = ticks(B);
  let hA = ZERO;
  let hB = ZERO;
  for (const e of A) hA = chain(hA, e.topics, traceData(e.topics[0], e.data));
  for (const e of B) hB = chain(hB, e.topics, traceData(e.topics[0], e.data));
  let first = -1;
  for (let i = 0; i < Math.max(A.length, B.length); ++i) {
    if (i >= A.length || i >= B.length || !same(A[i], B[i])) {
      first = i;
      break;
    }
  }
  const show = (E: Ev[], T: number[], i: number) =>
    i < E.length ? { tick: T[i], event: EVENT_NAMES[E[i].topics[0]] ?? E[i].topics[0], topics: E[i].topics, data: E[i].data, block: E[i].block } : null;
  // Equal through tick N: every event (in this filter) of ticks <= N agrees; the first difference is in tick N + 1.
  const throughTick = first < 0 ? tA[tA.length - 1] : (tA[first] ?? tA[tA.length - 1] + 1) - 1;
  // Every differing index (position by position, both lengths); the first 64 listed.
  const diffs: any[] = [];
  let nDiff = 0;
  for (let i = 0; i < Math.max(A.length, B.length); ++i) {
    if (i < A.length && i < B.length && same(A[i], B[i])) continue;
    ++nDiff;
    if (diffs.length < 64) diffs.push({ index: i, tick: tA[i] ?? tB[i], event: EVENT_NAMES[(A[i] ?? B[i]).topics[0]] ?? (A[i] ?? B[i]).topics[0] });
  }
  return {
    onchain: { events: A.length, hash: hA },
    foundry: { events: B.length, hash: hB },
    equal: hA === hB,
    firstDifference: first < 0 ? null : { index: first, onchain: show(A, tA, first), foundry: show(B, tB, first) },
    equalPrefixEvents: first < 0 ? A.length : first,
    equalThroughTick: throughTick,
    differingEvents: nDiff,
    differing: diffs,
  };
}

const [onPath, fPath, ...rest] = process.argv.slice(2);
if (!onPath || !fPath) {
  console.error("usage: mini_replay_compare.ts <onchain-trace.jsonl> <foundry-trace.jsonl> [--json <out>]");
  process.exit(2);
}
const on = load(onPath);
const fo = load(fPath);
const out = {
  onchain: onPath,
  foundry: fPath,
  full: compare(on, fo, () => true),
  modelPath: compare(on, fo, (e) => MODEL_PATH.has(e.topics[0])),
};
const j = rest.indexOf("--json");
if (j >= 0) writeFileSync(rest[j + 1], JSON.stringify(out, null, 1) + "\n");
console.log(JSON.stringify(out, null, 1));
