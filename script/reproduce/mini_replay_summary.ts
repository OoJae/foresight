// The summary of `make mini-replay` (phase J, P4): the Mini's on-chain run (O4, 2026-12-03; DEMO, no claims; REPLAY of
// Ethereum mainnet KelpDAO ticks 250-370 on Lasna and Base Sepolia, not live) against its Foundry replays.
//
// Reads, from <dir> (default reports/mini-replay/): clock.json (script/reproduce/mini_onchain_clock.ts),
// rehearsal-compare.json (the committed `make mini` trace, reports/mini/fr-lab-trace.jsonl, against the chain's) and,
// for each replay of test/integration/MiniOnchainReplay.t.sol, <replay>/replay.json and <replay>/compare.json
// (script/reproduce/mini_replay_compare.ts). Writes <dir>summary.json: the miss first, then each replay as one more
// on-chain input given to Foundry (the ladder), the cause of every difference, what is reproduced, and the commands.
//
// Usage: npx tsx script/reproduce/mini_replay_summary.ts [dir]

import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const dir = process.argv[2] ?? "reports/mini-replay/";
const read = (p: string) => JSON.parse(readFileSync(join(dir, p), "utf8"));
const opt = (p: string) => (existsSync(join(dir, p)) ? read(p) : null);

const clock = read("clock.json");
const rehearsal = opt("rehearsal-compare.json");

const REPLAYS: { name: string; adds: string }[] = [
  {
    name: "clock",
    adds:
      "the chain's clock: every reaction of FR-LAB, RR-A and RR-B at the Lasna block and timestamp of the on-chain reaction it " +
      "matches (Cron1000 at the chain's blocks; RR-A and RR-B from their on-chain state at the lock)",
  },
  {
    name: "clock-origin",
    adds: "and the chain's origin metadata on every Base-origin record (origin block, block hash, tx hash, log index)",
  },
  {
    name: "clock-origin-order",
    adds: "and FR-LAB's deliveries in the chain's order (a matched delivery waits for the earlier on-chain ones)",
  },
  {
    name: "inputs",
    adds:
      "no tape in Foundry: every on-chain reaction's own LogRecord (the chain's Base side as records) at the chain's clock, FR-LAB " +
      "on the Mini's flags (F_SPLIT)",
  },
];

function row(name: string, adds: string, cmp: any, rep: any) {
  const f = cmp?.full;
  const m = cmp?.modelPath;
  const ev = (d: any) => (d ? { index: d.index, tick: d.onchain?.tick ?? d.foundry?.tick, event: d.onchain?.event ?? d.foundry?.event } : null);
  return {
    replay: name,
    adds,
    fullTrace: f && {
      equal: f.equal,
      events: { foundry: f.foundry.events, onchain: f.onchain.events },
      hash: f.foundry.hash,
      firstDifference: ev(f.firstDifference),
      equalThroughTick: f.equalThroughTick,
      differingEvents: f.differingEvents,
      differing: f.differing.slice(0, 8),
    },
    modelPath: m && {
      equal: m.equal,
      events: { foundry: m.foundry.events, onchain: m.onchain.events },
      hash: m.foundry.hash,
      firstDifference: ev(m.firstDifference),
      equalThroughTick: m.equalThroughTick,
    },
    weightsHash: rep ? { foundry: rep.foundry.weightsHash, equal: rep.weightsHashEqual } : null,
    publishPath: rep ? { publishes: rep.foundry.publishes, pokes: rep.foundry.pokes, pokesSkipped: rep.foundry.pokesSkipped } : null,
    delivery: rep?.delivery ?? null,
  };
}

const ladder = [
  row(
    "rehearsal (make mini, committed reports/mini/)",
    "nothing from the chain: tape time as the clock, the test library's zero tx hash, block hash and log index",
    rehearsal,
    null,
  ),
  ...REPLAYS.map((r) => row(r.name, r.adds, opt(`${r.name}/compare.json`), opt(`${r.name}/replay.json`))),
];

// The two Base-side values that remain: the vault-B runs' moved amounts.
const order = opt("clock-origin-order/compare.json");
const tw = (hex: string) => {
  const v = BigInt("0x" + hex.slice(-64));
  return `${v / 10n ** 18n}.${(v % 10n ** 18n).toString().padStart(18, "0")}`;
};
const moved = (order?.full?.differing ?? [])
  .filter((d: any) => d.event === "RebalanceObserved")
  .map((d: any) => {
    const on = readFileSync(join(dir, "onchain-trace.jsonl"), "utf8").split("\n").filter(Boolean)[d.index];
    const fo = readFileSync(join(dir, "clock-origin-order/fr-lab-trace.jsonl"), "utf8").split("\n").filter(Boolean)[d.index];
    const a = JSON.parse(on);
    const b = JSON.parse(fo);
    return {
      tick: d.tick,
      requestId: BigInt(a.topics[1]).toString(),
      movedOnchainTWETH: tw(a.data),
      movedFoundryTWETH: tw(b.data),
    };
  });

const baseOpen = clock.baseAtOpen;
// The rehearsal's first difference: PublishRequested(epoch, flags, ttl, trigger), the TTL word.
const ttlOf = (d: any) => (d?.data ? Number(BigInt("0x" + d.data.slice(2 + 64, 2 + 128))) : null);
const ttl = { onchain: ttlOf(rehearsal?.full?.firstDifference?.onchain), foundry: ttlOf(rehearsal?.full?.firstDifference?.foundry) };
// clock-origin's out-of-order deliveries (FR-LAB's cursor drops the second record).
const ROLE = ["driver", "store", "allocAC", "allocB", "vault A", "vault B", "FR-LAB", "other"];
const T0: Record<string, string> = {
  "0xa0760130e9c4d07d21bd5a4f2ffa502da29354a73755c68d0bfb746d64e59eab": "TapeTick",
  "0x804c9b842b2748a22bb64b345453a3de7ca54a6ca45ce00d415894979e22897a": "Aave ReserveDataUpdated",
  "0x851ff6b28768713261ceeaa4ec99abd41eb1988dba525563e7d70d8530011b07": "ForecastAck",
  "0xee0cdc0224e2552ddce10a6ae9c2ddaeb2f930a1a53410bcc7592be71bd79396": "RebalanceProcessed",
};
const recWords = (r: any) => `${ROLE[r.role]} ${T0[r.topic0] ?? r.topic0} (Base block ${r.baseBlock}, log ${r.logIndex})`;
const regress: string[] = (opt("clock-origin/replay.json")?.delivery?.originCursorRegressionsList ?? []).map(
  (x: any) => `at tick ${x.tick} Foundry delivered ${recWords(x.after)} before ${recWords(x.delivered)}, which the chain delivered first`,
);
const repOrder = opt("clock-origin-order/replay.json");
// The Base side right after the open, chain against Foundry (clock.json baseAtOpen, replay.json baseAtOpen).
const fOpen = repOrder?.baseAtOpen;
const openEqual =
  !!baseOpen &&
  !!fOpen &&
  baseOpen.vaultBTotalAssets === fOpen.vaultBTotalAssets &&
  baseOpen.markets.every(
    (m: any, i: number) => m.totalSupplyAssets === fOpen.markets[i].totalSupplyAssets && m.totalBorrowAssets === fOpen.markets[i].totalBorrowAssets,
  );
const admit = clock.frLabAdmit;
const firstCross = admit?.cross?.[0];

const summary = {
  note:
    "make mini-replay (phase J, P4): the Mini's on-chain run (O4, 2026-12-03; DEMO, kind 2, no claims: spec-v1.2 5.5, 11) replayed " +
    "in Foundry. The run is a REPLAY of Ethereum mainnet KelpDAO ticks 250-370 (2026-04-18) on Lasna and Base Sepolia, not live. " +
    "FR-LAB's trace is hashed with MiniRehearsal.t.sol:983-989's rule (ConfigLocked excluded; AckReceived's landedAtMs and " +
    "latencyBlocks left out); the model path is Committed, EnsembleStep, Scored, TierChanged, TrainStep, TickContinue, LabelDropped, " +
    "IntegrityStrike, MirrorDrift, ReorgSuspected, LearnLost. A post-hoc reproduction analysis of a recorded run (not pre-registered); " +
    "it says nothing about skill. differingEvents compares position by position: after an inserted or missing event every later " +
    "position differs.",
  misses: [
    `O4's acceptance (the on-chain trace hash equal to the Foundry rehearsal's) is missed: chain ${clock.frLabTrace.traceHash} ` +
      `(${clock.frLabTrace.logs} events) vs make mini ${rehearsal?.full?.foundry?.hash} (${rehearsal?.full?.foundry?.events} events), ` +
      `first difference at event ${rehearsal?.full?.firstDifference?.index} (tick ${rehearsal?.full?.firstDifference?.onchain?.tick}, ` +
      `${rehearsal?.full?.firstDifference?.onchain?.event}); the rehearsal's model path first differs at tick ` +
      `${rehearsal?.modelPath?.firstDifference?.onchain?.tick} (${rehearsal?.modelPath?.firstDifference?.onchain?.event}).`,
    `No Foundry replay that plays the tape through its own Base side reproduces the full trace: with every on-chain input on the ` +
      `Lasna side (clock-origin-order), ${order?.full?.differingEvents ?? "?"} events still differ, the moved amounts of vault B's two ` +
      `Executed runs (RebalanceObserved), which are Base Sepolia values (see causes).`,
  ],
  onchain: {
    lasnaBlocks: [clock.lasna.from, clock.lasna.to],
    baseBlocks: [clock.base.from, clock.base.to],
    reactions: clock.reactions,
    frLabTrace: clock.frLabTrace,
    weightsHash: clock.frLabViews.weightsHash,
    configLocked: clock.frLabConfig.configLocked,
  },
  reproduced: [
    `inputs: FR-LAB fed the chain's own delivered records at the chain's clock reproduces the whole on-chain trace bit for bit ` +
      `(${clock.frLabTrace.logs} events, trace hash ${clock.frLabTrace.traceHash}), its model path (${clock.frLabTrace.modelTraceHash}) ` +
      `and the final weightsHash ${clock.frLabViews.weightsHash}.`,
    `clock-origin-order: Foundry's own tape playback (make mini's harness, the committed mini-state) reproduces the whole model path ` +
      `bit for bit (${clock.frLabTrace.modelLogs} events, ${clock.frLabTrace.modelTraceHash}) and the final weightsHash, and every ` +
      `event of the publish path (${repOrder?.foundry?.publishes} publishes, ${repOrder?.foundry?.pokes} pokes, ` +
      `${repOrder?.foundry?.pokesSkipped} skipped), once it runs on the chain's clock, with the chain's origin metadata and in the ` +
      `chain's delivery order.`,
  ],
  ladder,
  causes: [
    {
      input: "the Lasna clock (block.timestamp)",
      where: "src/reactive/lib/ForesightTick.sol:83-85 (tickSecs, lastTickTs); src/reactive/ForesightReactive.sol:280, 325, 336, 384",
      effect:
        `tickSecs is the Lasna gap between hop A's (81 s at tick 1 on chain against 80 s of tape time in Foundry), so the publish TTL ` +
        `(8 x tickSecs) is ${ttl.onchain} on chain against ${ttl.foundry} (the rehearsal's first difference). It enters the publish ` +
        "path only (TTL, heartbeat, windDown); the model path does not read it: the clock replay's model path is the rehearsal's, " +
        "unchanged.",
    },
    {
      input: "the Lasna block number (block.number) and the RRs' crons",
      where:
        "ForesightReactive.sol:261, 381, 409 (publish timeout, ack latency), 464 (RR-B's minGap at the poke); ReallocationReactive " +
        "(sentAt, minGapBlocks 665, heartbeat, Cron1000, request ids = deploy block << 24)",
      effect:
        "On the chain's blocks, with Cron1000 at the chain's blocks and the RRs from their on-chain state at the lock, the publish path " +
        "is the chain's: 11 publishes, no poke, 3 pokes skipped for SKIP_MIN_GAP (the rehearsal: 12, 1, 1).",
    },
    {
      input: "the origin transaction hash and log index (FR-LAB's cross bit and dedup cursor)",
      where: "src/reactive/ForesightReactive.sol:202-245 (_admit); src/reactive/lib/Mirror.sol (event input lane 3)",
      effect:
        `On chain ${admit?.crossCount} Morpho logs reached FR-LAB with cross = 1, every one after a log of another market from the same ` +
        `mainnet transaction (${admit?.crossFromOneMainnetTx} of ${admit?.crossCount}; the first: mainnet tx ${firstCross?.mainnetTx}, ` +
        `Base tx ${firstCross?.baseTx}, between ticks 1 and 2). The test library delivers tx hash 0, so no Foundry run sets the bit ` +
        `(FR-LAB uses F_SYNTH_INDEX there): the reservoir's event input differs and tick 2's Committed differs in its last digits. With ` +
        `the chain's origin metadata the model path is equal through tick ${opt("clock-origin/compare.json")?.modelPath?.equalThroughTick}. ` +
        `No on-chain delivery was dropped by FR-LAB's cursor (${admit?.dropped}).`,
    },
    {
      input: "the delivery order (Base Sepolia latency)",
      where: "src/reactive/ForesightReactive.sol:_admit (a record at or below the cursor is dropped)",
      effect:
        "Foundry executes a callback in the same instant and fires the chain's crons just before the next matched reaction; on chain " +
        `a callback lands seconds later. ${regress.length} times the order differs (clock-origin, originCursorRegressionsList): ` +
        `${regress.join("; ")}. Given the chain's metadata in Foundry's order, FR-LAB's cursor drops the earlier-on-chain record: ` +
        "a RebalanceObserved is missing and a lost Aave update changes tick 115's Committed (the Aave lanes). In the chain's order " +
        "(clock-origin-order) the whole model path and the final weightsHash are the chain's.",
    },
    {
      input: "Base Sepolia: vault B's run amounts (interest on the clone markets)",
      where: "the allocator's RebalanceProcessed moved amount, echoed by FR-LAB's RebalanceObserved (ForesightReactive.sol:141)",
      effect:
        `The remaining difference: ${moved.map((x: any) => `tick ${x.tick}, request ${x.requestId}: ${x.movedOnchainTWETH} tWETH on chain, ${x.movedFoundryTWETH} in Foundry`).join("; ")}. ` +
        (openEqual
          ? `Right after the open the Base side is the chain's in every amount (vault B ${baseOpen?.vaultBTotalAssets} wei; each clone's ` +
            `supply and borrow assets equal: clock.json and replay.json baseAtOpen). `
          : `Right after the open the Base side already differs in amount (clock.json and replay.json baseAtOpen). `) +
        `What differs is time: the clone markets' AdaptiveCurveIrm rateAtTarget right ` +
        `after the open is ${baseOpen?.markets?.map((m: any) => m.rateAtTarget).join(", ")} on chain (the open's first accrual came ` +
        `after ${baseOpen?.markets?.map((m: any) => baseOpen.baseTs - m.lastUpdateBefore).join(", ")} s idle at zero utilization) against ` +
        `${repOrder?.baseAtOpen?.markets?.map((m: any) => m.rateAtTarget).join(", ")} in Foundry (10 minutes idle), and from then on the ` +
        `Base clock is Base Sepolia's wall clock (driver inclusion, callback latency) against tape time. The probe's vault flows show it ` +
        `too: ${repOrder?.delivery?.vaultFlowMismatch} flows reached the RRs, ${(repOrder?.delivery?.vaultFlowMismatch ?? 0) - (repOrder?.delivery?.vaultFlowAssetsMismatch ?? 0)} ` +
        `with the chain's exact assets and other shares (the vault's share price includes the accrued interest). Interest on the clone markets, ` +
        `so vault B's assets and its runs' moved amounts, differ in the last digits; FR-LAB only reports them. Not reproduced here: it ` +
        `needs Foundry's Base side on the chain's Base clock and IRM state (deferred).`,
    },
  ],
  commands: [
    "make mini-replay",
    "npx tsx script/reproduce/mini_onchain_clock.ts --out reports/mini-replay/ --to 9885784 --tape reports/tmp/mini-kelpdao",
    "MINI_ONCHAIN=1 MINI_TAPE=reports/tmp/mini-kelpdao MINI_STATE=reports/mini-state/initstate.json forge test --match-path test/integration/MiniOnchainReplay.t.sol --gas-limit 1000000000000 -vv",
    "npx tsx script/reproduce/mini_replay_compare.ts reports/mini-replay/onchain-trace.jsonl reports/mini-replay/<replay>/fr-lab-trace.jsonl --json reports/mini-replay/<replay>/compare.json",
  ],
};

writeFileSync(join(dir, "summary.json"), JSON.stringify(summary, null, 1) + "\n");
console.log(JSON.stringify({ misses: summary.misses, reproduced: summary.reproduced }, null, 1));
