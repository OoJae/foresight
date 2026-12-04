import { existsSync, readFileSync } from "node:fs";
import {
  concat,
  createPublicClient,
  custom,
  decodeFunctionData,
  encodeAbiParameters,
  encodeEventTopics,
  encodeFunctionData,
  encodeFunctionResult,
  parseEther,
  toEventSelector,
  zeroAddress,
  type Abi,
  type AbiEvent,
  type Address,
  type Hex,
  type PublicClient,
} from "viem";
import { describe, expect, it } from "vitest";

import {
  ALLOC_EVENTS,
  BASE,
  CALLBACK_CFG,
  DRIVER_EVENTS,
  FR_EVENTS,
  LASNA,
  LOG_RECORD,
  PAYLOAD_ABI,
  PROBE_EVENTS,
  REGISTRY_VIEW,
  RR_EVENTS,
  RR_VIEW,
  Reader,
  STORE_EVENTS,
  SYSTEM,
  SYSTEM_ABI,
  TOPIC,
  VAULT_EVENTS,
  blockAtTime,
  callbackRequests,
  collect,
  decodeDelivered,
  decodePayload,
  decodeReactInput,
  firstDifference,
  flagNames,
  o4Note,
  render,
  sameCallback,
  sampleBlocks,
  spend,
  timing,
  traceHash,
  triggerNames,
  word,
  type Dep,
  type Ev,
  type RawLog,
  type RawReceipt,
  type RawTx,
} from "./mini_loops.ts";

/* ------------------------------------------------------------------------------------- real vectors (the Mini) */

/**
 * Read from the chains on 2026-12-03: FR-LAB's hop A reaction to tick 1 (Lasna 0x8265a2ea…), the CallbackRequest log
 * of its hop B (Lasna 0x1e4d0507…, epoch 1) and the Base Sepolia callback that delivered it (0x7323aaac…).
 */
const REAL = {
  hopAInput:
    "0xcebbda8d000000000000000000000000968d886fb53d0c145c3e6512e793b0a4bb6b347100000000000000000000000000000000000000000000000000000000000000400000000000000000000000000000000000000000000000000000000000014a3400000000000000000000000069c1d8b847cb3be53f2eb0457e3617829ac45583a0760130e9c4d07d21bd5a4f2ffa502da29354a73755c68d0bfb746d64e59eabcbefd25ea93ac8e4ecf94091387b5101ea3838dd0f76a1a42d883c09e55a6fe80000000000000000000000000000000000000000000000000000000000000001000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000001800000000000000000000000000000000000000000000000000000000003fe992f00000000000000000000000000000000000000000000000000000000000000037b7dd55554d91b53c58a0067e90287e04b9cc535d91532f18407c5fb3231ab79f27161be506f4c3e568bcc568f9b12428bacf8dcc58f692cf43931f8b9be81cd000000000000000000000000000000000000000000000000000000000000000400000000000000000000000000000000000000000000000000000000000001600000000000000000000000000000000000000000000000000000000069e3c0ee0000000000000000000000000000000000000000000000000000000000000040000000000000000000000000000000000000000000000000000000000000000800000000000000000000000000000000000000000000000000000000017c11fdb8fc70e82bc5bb53e773626fcc6a23f7eefa036918d7ef216ecfb1950a94a85e000000000000087075495b9dc19162a50000000000000798df5c29b4f761716e37e7484d642d90f14451f1910ba4b7b8e4c3ccdd0ec28f8b2bdb35479e472ba7000000000000058c5c30890df223f71e00000000000004fa3191cad8d11bcad8d0e50cdac92fe2172043f5e0c36532c6369d24947e40968f34a5e8819ca9ec5d000000000000003e1ddf412999b324300000000000000036603c0174c50882de00000000000e192f3aeadc300c4fd569000000000012b86c98077a67c49aa680",
  sysTopics: [
    "0xef94dbc611c4b95bf4b8ba34b413972180c2faf26fbb480befacedd83e07b133",
    "0x0000000000000000000000000000000000000000000000000000000000014a34",
    "0x000000000000000000000000968d886fb53d0c145c3e6512e793b0a4bb6b3471",
    "0x0000000000000000000000006961d8c49bd5cd9c1ce8f02352bfca638ab7ad75",
  ],
  sysData:
    "0x0000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000004000000000000000000000000000000000000000000000000000000000000002c000000000000000000000000000000000000000000000000000000000000000200000000000000000000000000000000000000000000000000000000000014a340000000000000000000000006961d8c49bd5cd9c1ce8f02352bfca638ab7ad7500000000000000000000000000000000000000000000000000000000000927c0000000000000000000000000000000000000000000000000000000000000008000000000000000000000000000000000000000000000000000000000000001e436a79db6000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000010000000000000000000000000000000000000000000000000000000000000288000000000000000000000000000000000000000000000000000000000000001000000000000000000000000000000000000000000000000000000000000000e00000000000000000000000000000000000000000000000000000000000000160d7b7160ae09377384e2601b3646b9a4480ecc303a95ad2de4c7077dc660266930000000000000000000000000000000000000000000000000000000000000003de0cbc6fea07ef3cab77e65bbeaaad4fbdd310309f111c12b6c45126eb0de6a913c96350cfae3e38a1580e73c3fadaa933ea0d85992155d493ee43e3e42fc7323d5ca71a9519eb7ac5f47cc53fb20f3012dae53f10c7f6b90015cb39a32b206f00000000000000000000000000000000000000000000000000000000000000030000000000000000000000000000000000000000000000000c9e7d218c0d66200000000000000000000000000000000000000000000000000c917a7643a078600000000000000000000000000000000000000000000000000c3f2ffae655e56800000000000000000000000000000000000000000000000000000000",
  cbInput:
    "0x8d1f0fa10000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000000004000000000000000000000000000000000000000000000000000000000000002c000000000000000000000000000000000000000000000000000000000000000200000000000000000000000000000000000000000000000000000000000014a340000000000000000000000006961d8c49bd5cd9c1ce8f02352bfca638ab7ad7500000000000000000000000000000000000000000000000000000000000927c0000000000000000000000000000000000000000000000000000000000000008000000000000000000000000000000000000000000000000000000000000001e436a79db6000000000000000000000000968d886fb53d0c145c3e6512e793b0a4bb6b347100000000000000000000000000000000000000000000000000000000000000010000000000000000000000000000000000000000000000000000000000000288000000000000000000000000000000000000000000000000000000000000001000000000000000000000000000000000000000000000000000000000000000e00000000000000000000000000000000000000000000000000000000000000160d7b7160ae09377384e2601b3646b9a4480ecc303a95ad2de4c7077dc660266930000000000000000000000000000000000000000000000000000000000000003de0cbc6fea07ef3cab77e65bbeaaad4fbdd310309f111c12b6c45126eb0de6a913c96350cfae3e38a1580e73c3fadaa933ea0d85992155d493ee43e3e42fc7323d5ca71a9519eb7ac5f47cc53fb20f3012dae53f10c7f6b90015cb39a32b206f00000000000000000000000000000000000000000000000000000000000000030000000000000000000000000000000000000000000000000c9e7d218c0d66200000000000000000000000000000000000000000000000000c917a7643a078600000000000000000000000000000000000000000000000000c3f2ffae655e56800000000000000000000000000000000000000000000000000000000",
} as const;

/** The Mini's addresses (reports/deployments/mini-*.json). */
const DEP: Dep = {
  frLab: "0x968D886fB53D0c145C3e6512e793b0a4bb6B3471",
  rrA: "0x0245AdbEbD66DB09224E3Ff0e815D269D76b6811",
  rrB: "0x5d0fC470DB288F6b997b2fa20A102000fa42e255",
  registry: "0x0357fc8eF0342FCfA149cFab04Fe954bCB7246E0",
  driver: "0x69c1d8B847Cb3BE53f2EB0457e3617829ac45583",
  store: "0x6961d8c49bd5cD9c1Ce8f02352bFcA638ab7ad75",
  allocA: "0xC3E8fe5932f19904c04bcF28dE409a1b556348d1",
  allocB: "0x6b350aDc35A094cACA440E7a6165df43ee5680C6",
  vaultA: "0xd3c461F4fe3584DEA1172794F1450E07D25656eb",
  vaultB: "0x6e35DB90d9B28381511Cd3FdcDCaF03b4A67bE03",
  probe: "0xD2e4EF1B665d81E4483b4Fc79Ac4dD615a2EAf1D",
};

describe("ops/mini_loops decoders, on the Mini's own transactions", () => {
  it("reads the LogRecord a reaction delivered: hop A of tick 1 reacted to the driver's TapeTick(1) on Base Sepolia", () => {
    const d = decodeReactInput(REAL.hopAInput)!;
    expect(d.target.toLowerCase()).toBe(DEP.frLab.toLowerCase());
    expect(d.record.chainId).toBe(BASE);
    expect(d.record.contract.toLowerCase()).toBe(DEP.driver.toLowerCase());
    expect(d.record.topics[0]).toBe(TOPIC.tapeTick);
    expect(d.record.topics[1]).toBe("0xcbefd25ea93ac8e4ecf94091387b5101ea3838dd0f76a1a42d883c09e55a6fe8"); // tapeId
    expect(BigInt(d.record.topics[2])).toBe(1n);
    expect(d.record.txHash).toBe("0xf27161be506f4c3e568bcc568f9b12428bacf8dcc58f692cf43931f8b9be81cd");
    expect(d.record.logIndex).toBe(4);
    expect(d.record.blockNumber).toBe(67_017_007);
    expect(decodeReactInput("0x")).toBeUndefined();
  });

  it("matches the Base callback to the Lasna request by payload, the first argument filled with FR-LAB", () => {
    const rc = {
      logs: [{ address: SYSTEM, topics: REAL.sysTopics, data: REAL.sysData, logIndex: "0x1" }],
    } as unknown as RawReceipt;
    const [req] = callbackRequests(rc);
    expect(req.sender.toLowerCase()).toBe(DEP.frLab.toLowerCase());
    expect(req.cfg).toMatchObject({ version: 0, chainId: BigInt(BASE), gasLimit: 600_000n });
    expect(req.cfg.recipient.toLowerCase()).toBe(DEP.store.toLowerCase());
    const call = decodePayload(req.cfg.payload)!;
    expect(call.fn).toBe("setForecast");
    expect(call.args.slice(0, 4)).toEqual([zeroAddress, 1n, 648, 16]); // epoch 1, ttl 648 (81 s x 8), STATUS
    const got = decodeDelivered(REAL.cbInput)!;
    expect(sameCallback(req.cfg, got, DEP.frLab)).toBe(true);
    expect(sameCallback(req.cfg, got, DEP.rrB)).toBe(false); // another requester
    const args = [...(decodeFunctionData({ abi: PAYLOAD_ABI, data: got.payload }).args as readonly unknown[])];
    args[1] = 2n;
    const epoch2 = {
      ...got,
      payload: encodeFunctionData({ abi: PAYLOAD_ABI, functionName: "setForecast", args } as never),
    };
    expect(epoch2.payload).not.toBe(got.payload);
    expect(sameCallback(req.cfg, epoch2, DEP.frLab)).toBe(false); // another epoch
    expect(sameCallback(req.cfg, { ...got, gasLimit: 1n }, DEP.frLab)).toBe(false);
    expect(decodeDelivered("0x1234")).toBeUndefined();
  });

  it("names triggers and flags", () => {
    expect(triggerNames(2)).toEqual(["TIER"]);
    expect(triggerNames(0x11)).toEqual(["DELTA", "STATUS"]);
    expect(flagNames(0x11)).toEqual(["GATE_OPEN", "KIND_DEMO"]);
    expect(flagNames(0x10)).toEqual(["KIND_DEMO"]);
  });

  it("decodes with the built ABI's selectors when out/ is built", () => {
    const p = "out/ForesightReactive.sol/ForesightReactive.json";
    if (!existsSync(p)) return;
    const abi = JSON.parse(readFileSync(p, "utf8")).abi as Abi;
    const built = new Set(abi.filter((x) => x.type === "event").map((x) => toEventSelector(x as AbiEvent)));
    for (const e of FR_EVENTS) expect(built.has(toEventSelector(e)), e.name).toBe(true);
  });
});

/* -------------------------------------------------------------------------------------------- pure helpers */

const ev = (name: string, topics: Hex[], data: Hex, block = 1, logIndex = 0): Ev => ({
  address: DEP.frLab,
  block,
  logIndex,
  tx: `0x${"aa".repeat(32)}`,
  topics,
  data,
  name,
  args: {},
});

describe("ops/mini_loops trace, cost and timing helpers", () => {
  it("chains the trace hash without ConfigLocked and with AckReceived reduced to its status", () => {
    const a = log(FR_EVENTS, "PublishRequested", { epoch: 1n, flags: 16, ttl: 648, trigger: 16 });
    const k1 = log(FR_EVENTS, "AckReceived", { epoch: 1n, status: 0, landedAtMs: 1_000n, latencyBlocks: 1n });
    const k2 = log(FR_EVENTS, "AckReceived", { epoch: 1n, status: 0, landedAtMs: 9_999n, latencyBlocks: 7n });
    const lock = log(FR_EVENTS, "ConfigLocked", {
      tierParamsHash: `0x${"11".repeat(32)}`,
      modelParamsHash: `0x${"22".repeat(32)}`,
      stateHash: `0x${"33".repeat(32)}`,
    });
    const t1 = traceHash([
      ev("ConfigLocked", lock.topics, lock.data),
      ev("PublishRequested", a.topics, a.data),
      ev("AckReceived", k1.topics, k1.data),
    ]);
    const t2 = traceHash([ev("PublishRequested", a.topics, a.data), ev("AckReceived", k2.topics, k2.data)]);
    expect(t1.lines).toHaveLength(2);
    expect(t1.hash).toBe(t2.hash); // timing fields left out
    const b = log(FR_EVENTS, "PublishRequested", { epoch: 1n, flags: 16, ttl: 640, trigger: 16 });
    const t3 = traceHash([ev("PublishRequested", b.topics, b.data), ev("AckReceived", k1.topics, k1.data)]);
    expect(t3.hash).not.toBe(t1.hash); // a ttl of 640 instead of 648 is a different trace
    expect(firstDifference(t1.lines, t3.lines)).toBe(0);
    expect(firstDifference(t1.lines, t1.lines)).toBe(-1);
    expect(firstDifference(t1.lines, t1.lines.slice(0, 1))).toBe(1);
  });

  it("recomputes the recorded on-chain trace hash from reports/mini-onchain-trace.jsonl", () => {
    const j = "reports/mini-onchain.json";
    const l = "reports/mini-onchain-trace.jsonl";
    if (!existsSync(j) || !existsSync(l)) return;
    const lines = readFileSync(l, "utf8")
      .trim()
      .split("\n")
      .map((x) => JSON.parse(x) as { event: string; topics: Hex[]; data: Hex });
    const t = traceHash(lines.map((x) => ev(x.event, x.topics, x.data)));
    expect(t.hash).toBe(JSON.parse(readFileSync(j, "utf8")).trace.traceHash);
  });

  it("counts spend from balance minus debt and keeps top-ups apart", () => {
    expect(
      spend([
        { block: 1, balance: 30n, debt: 0n },
        { block: 2, balance: 25n, debt: 0n },
        { block: 3, balance: 25n, debt: 2n }, // debt grows: spent 2
        { block: 4, balance: 23n, debt: 0n }, // debt paid from the balance: nothing spent
        { block: 5, balance: 33n, debt: 0n }, // a top-up
        { block: 6, balance: 32n, debt: 0n },
      ]),
    ).toEqual({ spent: 8n, topUps: 10n });
    expect(sampleBlocks(100n, 350n, 100n, [250n, 999n])).toEqual([100n, 200n, 250n, 300n, 350n]);
  });

  it("formats timing per clock", () => {
    expect(
      timing({
        base: { originToCallbackSec: 2, originToCallbackBlocks: 9 },
        lasna: { reactionToAckSec: 2, reactionToAckBlocks: 2 },
        crossChain: { pingToAckSec: 1 },
      }),
    ).toBe("ping -> ack 1 s (two clocks); Base 9 blocks, 2 s; Lasna 2 blocks, 2 s");
    expect(timing({ base: {}, lasna: { requestToAckSec: 1, requestToAckBlocks: 1 }, crossChain: {} })).toBe(
      "ping -> ack ? s (two clocks); Lasna 1 block, 1 s",
    );
  });
});

describe("ops/mini_loops note: O4's acceptance first, then the causes P4's post-hoc clock replay gives", () => {
  const ON = `0x${"c".repeat(64)}` as Hex;
  const F = `0x${"a".repeat(64)}` as Hex;
  const pubData = (ttl: number) => concat([word(16), word(ttl), word(16)]);
  const trace = {
    traceHash: ON,
    events: 949,
    foundry: {
      traceHash: F,
      events: 951,
      equal: false,
      firstDifference: {
        index: 2,
        onchain: { event: "PublishRequested", data: pubData(648) },
        foundry: { event: "PublishRequested", tick: 1, data: pubData(640) },
      },
    },
  };
  const MODEL_REH = `0x${"8".repeat(64)}`;
  const ladder = (over: { inputsHash?: string; clockModel?: string; rehHash?: string } = {}) => ({
    ladder: [
      {
        replay: "rehearsal (make mini, committed reports/mini/)",
        fullTrace: { equal: false, hash: over.rehHash ?? F, events: { foundry: 951, onchain: 949 } },
        modelPath: { equal: false, hash: MODEL_REH, firstDifference: { tick: 2, event: "Committed" } },
      },
      {
        replay: "clock",
        fullTrace: { equal: false, hash: `0x${"e".repeat(64)}`, events: { foundry: 949, onchain: 949 } },
        modelPath: { equal: false, hash: over.clockModel ?? MODEL_REH, firstDifference: { tick: 2, event: "Committed" } },
      },
      {
        replay: "inputs",
        fullTrace: { equal: true, hash: over.inputsHash ?? ON, events: { foundry: 949, onchain: 949 } },
        modelPath: { equal: true, hash: `0x${"9".repeat(64)}`, firstDifference: null },
      },
    ],
  });
  const sentences = (s: string) => s.trim().split(/(?<=\.) (?=[A-Z])/);

  it("says met when the hashes are equal, and nothing without a Foundry trace", () => {
    expect(o4Note({ ...trace, foundry: { ...trace.foundry, equal: true } })).toMatch(/is met: 0xc{64}\. $/);
    expect(o4Note({ traceHash: ON, events: 949 })).toBe("");
  });

  it("gives the miss first and reads the first difference's ttl from the record: the Lasna clock sets it", () => {
    const n = o4Note(trace);
    expect(n.startsWith("Misses first: O4's acceptance")).toBe(true);
    expect(n).toContain(`is MISSED: 949 events and ${ON} on chain, 951 and ${F} in Foundry.`);
    expect(n).toContain("is tick 1's PublishRequested: its publish ttl (8 x tickSecs) is 648 on chain against 640 in Foundry");
    expect(n).toContain("from the Lasna clock (block.timestamp: tickSecs 81 s on chain against 80 s of tape time in Foundry)");
    // No replay summary: no cause beyond the record, and never the refuted "the model's inputs follow" the clock.
    expect(n).not.toMatch(/post hoc|cross|inputs follow/i);
  });

  it("adds the post-hoc causes from the clock replay's summary, each sentence saying post hoc", () => {
    const n = o4Note(trace, ladder());
    expect(n.indexOf("is MISSED")).toBeLessThan(n.indexOf("Post hoc"));
    expect(n).toContain("the Lasna clock enters only the publish path (ttl, heartbeat, wind-down)");
    expect(n).toContain("the model path first differs at tick 2 (Committed) through FR-LAB's cross bit");
    expect(n).toContain(
      `Post hoc, Foundry, fed the chain's own delivered records at the chain's clock, reproduces FR-LAB's 949 on-chain events byte for byte (trace hash ${ON})`,
    );
    expect(n).toContain("does not turn O4's MISSED into a pass");
    expect(n).not.toMatch(/inputs follow|no Foundry run/i);
    for (const s of sentences(n)) if (/replay|cross bit|reproduces|model path/i.test(s)) expect(s, s).toMatch(/^Post hoc/);
  });

  it("leaves out what the summary does not support", () => {
    // A summary for another run (its rehearsal hash is not this record's): no cause from it at all.
    expect(o4Note(trace, ladder({ rehHash: `0x${"1".repeat(64)}` }))).not.toMatch(/post hoc/i);
    // The clock rung's model path differs from the rehearsal's: no "clock enters only the publish path".
    expect(o4Note(trace, ladder({ clockModel: `0x${"2".repeat(64)}` }))).not.toContain("enters only the publish path");
    // The inputs rung does not give this record's hash: no reproduction sentence.
    expect(o4Note(trace, ladder({ inputsHash: `0x${"3".repeat(64)}` }))).not.toContain("byte for byte");
  });

  it("the recorded note opens with the note of the record's own trace and P4's committed summary", () => {
    const j = "reports/mini-onchain.json";
    const r = "reports/mini-replay/summary.json";
    if (!existsSync(j) || !existsSync(r)) return;
    const rec = JSON.parse(readFileSync(j, "utf8")) as { note: string; trace: Parameters<typeof o4Note>[0] };
    const want = o4Note(rec.trace, JSON.parse(readFileSync(r, "utf8")));
    expect(want).toContain("byte for byte");
    expect(rec.note.startsWith(want)).toBe(true);
    expect(rec.note).toContain("is tick 1's PublishRequested: its publish ttl (8 x tickSecs) is 648 on chain against 640 in Foundry");
  });
});

/* ------------------------------------------------------------------------------------ a scripted two-chain run */

function log(abi: Abi, name: string, args: Record<string, unknown>): { topics: Hex[]; data: Hex } {
  const item = abi.find((x) => x.type === "event" && x.name === name) as AbiEvent;
  const indexed = Object.fromEntries(item.inputs.filter((i) => i.indexed).map((i) => [i.name!, args[i.name!]]));
  const topics = encodeEventTopics({ abi: [item], eventName: name, args: indexed } as never) as Hex[];
  const rest = item.inputs.filter((i) => !i.indexed);
  return {
    topics,
    data: encodeAbiParameters(
      rest,
      rest.map((i) => args[i.name!]),
    ),
  };
}

const h = (s: string) => `0x${s.padEnd(64, "0")}` as Hex;
const hex = (n: number | bigint) => `0x${BigInt(n).toString(16)}` as Hex;

interface TxSpec {
  hash: Hex;
  block: number;
  from: Address;
  to: Address;
  input?: Hex;
  logs: ({ address: Address; logIndex: number } & { topics: Hex[]; data: Hex })[];
  ref?: { chainId: number; tx: Hex; logIndex: number };
  gasUsed?: bigint;
  price?: bigint;
  l1Fee?: bigint;
}

/** A scripted JSON-RPC node: logs with a range cap, receipts (Reactive ref fields too), txs, blocks (pruned below a
 * floor, as publicnode is), balances, nonces and eth_call. It records every call. */
class ScriptedChain {
  logs: RawLog[] = [];
  receipts = new Map<string, RawReceipt>();
  txs = new Map<string, RawTx>();
  calls: { method: string; params: unknown[] }[] = [];
  balance: (a: Address, b: number) => bigint = () => 0n;
  nonce: (a: Address, b: number) => number = () => 0;
  call: (to: Address, data: Hex, b: number) => Hex = () => "0x";

  constructor(
    public head: number,
    public ts: (b: number) => number,
    public maxRange: number,
    public prunedBelow = 0,
  ) {}

  add(t: TxSpec) {
    const logs: RawLog[] = t.logs.map((l) => ({
      address: l.address,
      topics: l.topics,
      data: l.data,
      blockNumber: hex(t.block),
      transactionHash: t.hash,
      logIndex: hex(l.logIndex),
    }));
    this.logs.push(...logs);
    const gas = t.gasUsed ?? 100_000n;
    const price = t.price ?? 1_000n;
    this.receipts.set(t.hash.toLowerCase(), {
      transactionHash: t.hash,
      blockNumber: hex(t.block),
      from: t.from,
      to: t.to,
      status: "0x1",
      gasUsed: hex(gas),
      effectiveGasPrice: hex(price),
      l1Fee: t.l1Fee !== undefined ? hex(t.l1Fee) : undefined,
      logs,
      ...(t.ref ? { refChainId: hex(t.ref.chainId), refTx: t.ref.tx, refEventIndex: hex(t.ref.logIndex) } : {}),
    });
    this.txs.set(t.hash.toLowerCase(), {
      hash: t.hash,
      from: t.from,
      to: t.to,
      input: t.input ?? "0x",
      blockNumber: hex(t.block),
    });
  }

  client(): PublicClient {
    return createPublicClient({
      transport: custom(
        {
          request: async ({ method, params }: { method: string; params: unknown[] }) => {
            this.calls.push({ method, params });
            const p = params as [any, any];
            if (method === "eth_blockNumber") return hex(this.head);
            if (method === "eth_getLogs") {
              const lo = Number(BigInt(p[0].fromBlock));
              const hi = Number(BigInt(p[0].toBlock));
              if (hi - lo + 1 > this.maxRange)
                throw Object.assign(new Error("getLogs request exceeded max allowed range"), { code: -32012 });
              return this.logs.filter(
                (l) =>
                  l.address.toLowerCase() === String(p[0].address).toLowerCase() &&
                  Number(l.blockNumber) >= lo &&
                  Number(l.blockNumber) <= hi,
              );
            }
            if (method === "eth_getTransactionReceipt") return this.receipts.get(String(p[0]).toLowerCase()) ?? null;
            if (method === "eth_getTransactionByHash") return this.txs.get(String(p[0]).toLowerCase()) ?? null;
            if (method === "eth_getBlockByNumber") {
              const b = Number(BigInt(p[0]));
              if (b < this.prunedBelow)
                throw Object.assign(new Error(`pruned history unavailable: requested ${b}`), { code: 4444 });
              return b > this.head ? null : { number: hex(b), timestamp: hex(this.ts(b)) };
            }
            if (method === "eth_getBalance") return hex(this.balance(p[0], Number(BigInt(p[1]))));
            if (method === "eth_getTransactionCount") return hex(this.nonce(p[0], Number(BigInt(p[1]))));
            if (method === "eth_call") return this.call(p[0].to, p[0].data, Number(BigInt(p[1])));
            throw new Error(`scripted node: ${method} not scripted`);
          },
        },
        { retryCount: 0 },
      ),
    }) as PublicClient;
  }
}

const reactInput = (
  target: Address,
  r: {
    chainId: number;
    contract: Address;
    topics: Hex[];
    data: Hex;
    blockNumber: number;
    txHash: Hex;
    logIndex: number;
  },
): Hex => {
  const t = (i: number) => BigInt(r.topics[i] ?? 0);
  return concat([
    "0xcebbda8d",
    encodeAbiParameters(
      [{ type: "address" }, LOG_RECORD],
      [
        target,
        {
          chainId: BigInt(r.chainId),
          contractAddress: r.contract,
          topic0: t(0),
          topic1: t(1),
          topic2: t(2),
          topic3: t(3),
          data: r.data,
          blockNumber: BigInt(r.blockNumber),
          opCode: BigInt(r.topics.length),
          blockHash: 0n,
          txHash: BigInt(r.txHash),
          logIndex: BigInt(r.logIndex),
        },
      ],
    ),
  ]);
};
const cfg = (recipient: Address, gasLimit: bigint, payload: Hex) =>
  encodeAbiParameters([CALLBACK_CFG], [{ chainId: BigInt(BASE), recipient, gasLimit, payload }]);
const deliver = (config: Hex) =>
  encodeFunctionData({ abi: SYSTEM_ABI, functionName: "deliverCallback", args: [0, config] });

const DEPLOYER: Address = "0x791a79f22c9e78e94ce79494929d36e0c4481497";
const RELAYER: Address = "0xf9f61c1d3325e2d4abb55dd9e0db84f7a0d914b0";
const PROXY: Address = "0x476f44b11f5c942c58f4c8e3d0300e5710743585";
const TAPE_ID = h("cbef");
const TAPE_HASH = h("70da");
const SCHEDULE = h("679c");
const PROBE_SCHEDULE = h("614c");
const REQ_ID = (9_870_000n << 24n) + 1n;
const MOVED = 9_673_073_730_062_980_532n;

/**
 * One publish loop and one vault B rebalance, as on chain: Lasna (lock at 1,000; 1 s blocks; head 1,200) and Base
 * Sepolia (4 blocks a second, ~100 s ahead of nothing in particular; pruned below 4,000; head 5,100).
 */
function world(tamper: { payload?: boolean; ref?: boolean } = {}) {
  const lasnaTs = (b: number) => 1_000_000 + b;
  const baseTs = (b: number) => 1_001_100 + Math.floor((b - 5010) / 4);
  const lasna = new ScriptedChain(1200, lasnaTs, 30_000, 0);
  const base = new ScriptedChain(5100, baseTs, 200, 4000);
  const tx = (c: string) => h(c);

  // ---- Base Sepolia: the run's driver txs (deployer), the vault flow, the callbacks (relayer -> proxy).
  base.add({
    hash: tx("b9"),
    block: 4995,
    from: DEPLOYER,
    to: DEP.probe,
    logs: [
      {
        address: DEP.probe,
        logIndex: 0,
        ...log(PROBE_EVENTS, "ScheduleSealed", { hash: PROBE_SCHEDULE, count: 18n, totalAssets: 5n }),
      },
    ],
  });
  const driverTx = (hash: Hex, block: number, logs: TxSpec["logs"]) =>
    base.add({ hash, block, from: DEPLOYER, to: DEP.driver, logs, gasUsed: 50_000n, price: 6_000_000n, l1Fee: 1_234n });
  driverTx(tx("be"), 5000, [
    { address: DEP.driver, logIndex: 0, ...log(DRIVER_EVENTS, "ExpectedScheduleSet", { scheduleHash: SCHEDULE }) },
  ]);
  driverTx(tx("b0"), 5001, [
    {
      address: DEP.driver,
      logIndex: 0,
      ...log(DRIVER_EVENTS, "TapeOpened", {
        tapeId: TAPE_ID,
        srcChainId: 1n,
        srcMorpho: DEP.vaultA,
        fromBlock: 24_908_279n,
        toBlock: 24_909_081n,
        fromTime: 1_776_533_662n,
        tickSeconds: 80,
        tapeHash: TAPE_HASH,
        flags: 11,
        label: "REPLAY of Ethereum mainnet. NOT LIVE.",
        snapshot: [1n, 2n],
      }),
    },
  ]);
  // A frame: one mainnet log re-emitted by the driver, then the probe's withdrawal from vault B.
  const supply = log(VAULT_EVENTS, "Deposit", { sender: DEP.vaultA, onBehalf: DEP.vaultA, assets: 1n, shares: 1n });
  const morphoSupply = {
    topics: [
      toEventSelector("Supply(bytes32,address,address,uint256,uint256)"),
      h("11"),
      `0x${"0".repeat(24)}${DEP.vaultA.slice(2)}`,
      `0x${"0".repeat(24)}${DEP.vaultA.slice(2)}`,
    ] as Hex[],
    data: supply.data,
  };
  const withdraw = log(VAULT_EVENTS, "Withdraw", {
    sender: DEP.probe,
    receiver: DEP.probe,
    onBehalf: DEP.probe,
    assets: parseEther("1"),
    shares: 1n,
  });
  driverTx(tx("bf"), 5003, [
    {
      address: DEP.driver,
      logIndex: 0,
      ...log(DRIVER_EVENTS, "TapeFrame", {
        seq: 1n,
        srcBlock: 24_908_300n,
        srcTxHash: h("5a"),
        tapeTime: 1_776_533_700n,
        nLogs: 2,
        nReemitted: 1,
      }),
    },
    { address: DEP.vaultB, logIndex: 1, ...withdraw },
    { address: DEP.driver, logIndex: 2, ...morphoSupply },
  ]);
  const tick = log(DRIVER_EVENTS, "TapeTick", {
    tapeId: TAPE_ID,
    tickNo: 1n,
    tapeTime: 1_776_533_742n,
    truth: [1n, 2n],
  });
  driverTx(tx("b1"), 5010, [{ address: DEP.driver, logIndex: 3, ...tick }]);
  driverTx(tx("bz"), 5020, [
    {
      address: DEP.driver,
      logIndex: 0,
      ...log(DRIVER_EVENTS, "TapeClosed", {
        tapeId: TAPE_ID,
        runningHash: TAPE_HASH,
        hashMatches: true,
        frames: 1n,
        logs: 2n,
        ticks: 1n,
      }),
    },
    {
      address: DEP.driver,
      logIndex: 1,
      ...log(DRIVER_EVENTS, "TapeAttested", { tapeId: TAPE_ID, scheduleHash: SCHEDULE, scheduleMatches: true }),
    },
  ]);

  // ---- Lasna: RR-B reacts to the flow (5003) and requests a rebalance of vault B.
  const rebalanceReq = encodeFunctionData({
    abi: PAYLOAD_ABI,
    functionName: "rebalance",
    args: [zeroAddress, DEP.vaultB, REQ_ID],
  });
  const rebalanceGot = encodeFunctionData({
    abi: PAYLOAD_ABI,
    functionName: "rebalance",
    args: [DEP.rrB, DEP.vaultB, REQ_ID],
  });
  const flowRec = {
    chainId: BASE,
    contract: DEP.vaultB,
    ...withdraw,
    blockNumber: 5003,
    txHash: tx("bf"),
    logIndex: 1,
  };
  lasna.add({
    hash: tx("1a"),
    block: 1050,
    from: RELAYER,
    to: SYSTEM,
    ref: { chainId: BASE, tx: tx("bf"), logIndex: 1 },
    input: reactInput(DEP.rrB, flowRec),
    logs: [
      {
        address: SYSTEM,
        logIndex: 0,
        ...log(SYSTEM_ABI, "CallbackRequest", {
          chainId_: BigInt(BASE),
          sender_: DEP.rrB,
          recipient_: DEP.allocB,
          version_: 0,
          configuration_: cfg(DEP.allocB, 3_000_000n, rebalanceReq),
        }),
      },
      {
        address: DEP.rrB,
        logIndex: 1,
        ...log(RR_EVENTS, "RebalanceRequested", { chainId: BigInt(BASE), vault: DEP.vaultB, requestId: REQ_ID }),
      },
    ],
  });
  // Base: allocator B runs it (Executed) in the callback.
  const processed = log(ALLOC_EVENTS, "RebalanceProcessed", {
    vault: DEP.vaultB,
    requestId: REQ_ID,
    status: 0,
    moved: MOVED,
    reason: "0x",
  });
  base.add({
    hash: tx("ba"),
    block: 5005,
    from: RELAYER,
    to: PROXY,
    input: deliver(cfg(DEP.allocB, 3_000_000n, rebalanceGot)),
    logs: [{ address: DEP.allocB, logIndex: 0, ...processed }],
  });
  // Lasna: RR-B's ack and FR-LAB's RebalanceObserved, both reacting to that log.
  const procRec = {
    chainId: BASE,
    contract: DEP.allocB,
    ...processed,
    blockNumber: 5005,
    txHash: tx("ba"),
    logIndex: 0,
  };
  lasna.add({
    hash: tx("1b"),
    block: 1051,
    from: RELAYER,
    to: SYSTEM,
    ref: { chainId: BASE, tx: tx("ba"), logIndex: 0 },
    input: reactInput(DEP.rrB, procRec),
    logs: [
      {
        address: DEP.rrB,
        logIndex: 0,
        ...log(RR_EVENTS, "AckReceived", { chainId: BigInt(BASE), vault: DEP.vaultB, requestId: REQ_ID, status: 0 }),
      },
    ],
  });
  lasna.add({
    hash: tx("1c"),
    block: 1051,
    from: RELAYER,
    to: SYSTEM,
    ref: { chainId: BASE, tx: tx("ba"), logIndex: 0 },
    input: reactInput(DEP.frLab, procRec),
    logs: [
      {
        address: DEP.frLab,
        logIndex: 1,
        ...log(FR_EVENTS, "RebalanceObserved", { requestId: REQ_ID, status: 0, moved: MOVED }),
      },
    ],
  });

  // ---- The publish loop: lock, hop A (TapeTick 1), hop B (scores, opens the gate, publishes), the callback, the ack.
  lasna.add({
    hash: tx("10"),
    block: 1000,
    from: DEPLOYER,
    to: DEP.frLab,
    logs: [
      {
        address: DEP.frLab,
        logIndex: 0,
        ...log(FR_EVENTS, "ConfigLocked", {
          tierParamsHash: h("10f8"),
          modelParamsHash: h("7e69"),
          stateHash: h("db81"),
        }),
      },
    ],
  });
  const tickRec = { chainId: BASE, contract: DEP.driver, ...tick, blockNumber: 5010, txHash: tx("b1"), logIndex: 3 };
  const cont = log(FR_EVENTS, "TickContinue", { tick: 1n, hop: 1, arg: 0n });
  lasna.add({
    hash: tx("2a"),
    block: 1100,
    from: RELAYER,
    to: SYSTEM,
    input: reactInput(DEP.frLab, tickRec),
    ref: { chainId: BASE, tx: tamper.ref ? tx("b0") : tx("b1"), logIndex: 3 },
    logs: [
      { address: DEP.frLab, logIndex: 0, ...log(FR_EVENTS, "Committed", { tick: 1n, committed: [7n, 8n, 9n] }) },
      { address: DEP.frLab, logIndex: 1, ...cont },
    ],
  });
  const ids = [h("de0c"), h("13c9"), h("3d5c")];
  const q90 = [1n, 2n, 3n];
  const tag = h("d7b7");
  const setReq = encodeFunctionData({
    abi: PAYLOAD_ABI,
    functionName: "setForecast",
    args: [zeroAddress, 1n, 640, 0x11, ids, q90, tag],
  });
  const setGot = encodeFunctionData({
    abi: PAYLOAD_ABI,
    functionName: "setForecast",
    args: [DEP.frLab, tamper.payload ? 2n : 1n, 640, 0x11, ids, q90, tag],
  });
  lasna.add({
    hash: tx("2b"),
    block: 1101,
    from: RELAYER,
    to: SYSTEM,
    ref: { chainId: LASNA, tx: tx("2a"), logIndex: 1 },
    input: reactInput(DEP.frLab, {
      chainId: LASNA,
      contract: DEP.frLab,
      ...cont,
      blockNumber: 1100,
      txHash: tx("2a"),
      logIndex: 1,
    }),
    logs: [
      {
        address: DEP.frLab,
        logIndex: 0,
        ...log(FR_EVENTS, "Scored", { tick: 1n, slot: 0, kind: 2, y: 5n, committed: 6n, covered: true }),
      },
      {
        address: DEP.frLab,
        logIndex: 1,
        ...log(FR_EVENTS, "TierChanged", {
          from: 0,
          to: 1,
          reason: 0,
          ratio: 982_056_736_946_105_957n,
          coverage: 878_906_250_000_000_000n,
          eMin: -204_101_562_500_000_000n,
        }),
      },
      {
        address: SYSTEM,
        logIndex: 2,
        ...log(SYSTEM_ABI, "CallbackRequest", {
          chainId_: BigInt(BASE),
          sender_: DEP.frLab,
          recipient_: DEP.store,
          version_: 0,
          configuration_: cfg(DEP.store, 600_000n, setReq),
        }),
      },
      {
        address: DEP.frLab,
        logIndex: 3,
        ...log(FR_EVENTS, "PublishRequested", { epoch: 1n, flags: 0x11, ttl: 640, trigger: 2 }),
      },
    ],
  });
  const ack = log(STORE_EVENTS, "ForecastAck", {
    rc: DEP.frLab,
    epoch: 1n,
    status: 0,
    landedAtMs: 1_001_101_250n,
    flags: 0x11,
    modelTag: tag,
    states: [],
  });
  base.add({
    hash: tx("bc"),
    block: 5015,
    from: RELAYER,
    to: PROXY,
    input: deliver(cfg(DEP.store, 600_000n, setGot)),
    logs: [{ address: DEP.store, logIndex: 2, ...ack }],
  });
  lasna.add({
    hash: tx("2c"),
    block: 1102,
    from: RELAYER,
    to: SYSTEM,
    ref: { chainId: BASE, tx: tx("bc"), logIndex: 2 },
    input: reactInput(DEP.frLab, {
      chainId: BASE,
      contract: DEP.store,
      ...ack,
      blockNumber: 5015,
      txHash: tx("bc"),
      logIndex: 2,
    }),
    logs: [
      {
        address: DEP.frLab,
        logIndex: 0,
        ...log(FR_EVENTS, "AckReceived", { epoch: 1n, status: 0, landedAtMs: 1_001_101_250n, latencyBlocks: 1n }),
      },
      { address: DEP.frLab, logIndex: 1, ...log(FR_EVENTS, "RRPokeSkipped", { epoch: 1n, reason: 7 }) },
    ],
  });

  // ---- State: balances (FR-LAB burns 0.001 a block; RR-A is topped up by 1 at block 1150), nonces, eth_call.
  lasna.balance = (a, b) => {
    const spent = BigInt(Math.max(0, b - 1000)) * 10n ** 15n;
    if (a === DEP.frLab) return parseEther("30") - spent;
    if (a === DEP.rrA) return parseEther("2") - spent / 10n + (b >= 1150 ? parseEther("1") : 0n);
    return parseEther("2") - spent / 10n;
  };
  const views = [...RR_VIEW, ...REGISTRY_VIEW, ...SYSTEM_ABI] as Abi;
  lasna.call = (to, data) => {
    const d = decodeFunctionData({ abi: views, data });
    if (to === DEP.rrB && d.functionName === "vaultInfo") {
      return encodeFunctionResult({
        abi: RR_VIEW,
        functionName: "vaultInfo",
        result: [
          {
            minGapBlocks: 665n,
            ackTimeoutBlocks: 1847n,
            heartbeatBlocks: 15956n,
            maxAttempts: 3,
            callbackGasLimit: 3_000_000n,
            minFlowAssets: 5n,
          },
          {
            dirty: true,
            attempts: 0,
            failures: 0,
            ranLate: false,
            inFlight: 0n,
            sentAt: 1050n,
            lastHeartbeat: 1050n,
            timedOut: 0n,
          },
          [],
        ],
      });
    }
    if (to === DEP.registry && d.functionName === "count")
      return encodeFunctionResult({ abi: REGISTRY_VIEW, functionName: "count", result: 3n });
    if (to === DEP.registry && d.functionName === "entry") {
      const hash = [h("0819"), SCHEDULE, PROBE_SCHEDULE][Number(d.args![0])];
      return encodeFunctionResult({
        abi: REGISTRY_VIEW,
        functionName: "entry",
        result: { kind: h("54415045"), hash, blockNumber: 900n, timestamp: 1n, futureBlock: false },
      });
    }
    if (to === SYSTEM && d.functionName === "debt") return encodeAbiParameters([{ type: "uint256" }], [0n]);
    throw new Error(`scripted eth_call: ${to} ${d.functionName}`);
  };
  const fee = 50_000n * 6_000_000n + 1_234n;
  base.balance = (a, b) =>
    a.toLowerCase() === DEPLOYER
      ? parseEther("0.1") - fee * BigInt([4999, 5000, 5001, 5003, 5010, 5020].filter((x) => x <= b).length - 1)
      : 0n;
  base.nonce = (a, b) => 100 + [5000, 5001, 5003, 5010, 5020].filter((x) => x <= b).length;
  return { lasna, base };
}

async function run(tamper: { payload?: boolean; ref?: boolean } = {}) {
  const w = world(tamper);
  const lasna = new Reader(w.lasna.client(), LASNA, 100n, 3);
  const base = new Reader(w.base.client(), BASE, 200n, 3);
  const c = await collect({
    lasna,
    base,
    dep: DEP,
    frAbi: FR_EVENTS,
    lockBlock: 1000n,
    committed: { tapeId: TAPE_ID, tapeHash: TAPE_HASH, scheduleHash: SCHEDULE, probeScheduleHash: PROBE_SCHEDULE },
    sampleStep: 50n,
  });
  return { c, w };
}

describe("ops/mini_loops collect, on a scripted Lasna and Base Sepolia", () => {
  it("rebuilds the publish loop leg by leg and verifies every join", async () => {
    const { c, w } = await run();
    expect(c.publish).toHaveLength(1);
    const l = c.publish[0];
    expect(l.checks).toEqual({
      refsAgree: true,
      hopChain: true,
      originTapeTick: true,
      originOnBase: true,
      callbackRequested: true,
      callbackDelivered: true,
      ackFlagsMatch: true,
      ackStatusMatch: true,
      latencyBlocksMatch: true,
      ackReacted: true,
      blockOrder: true,
    });
    expect(l.verified).toBe(true);
    expect([l.epoch, l.tick, l.triggers, l.flagNames, l.ttl]).toEqual([
      1,
      1,
      ["TIER"],
      ["GATE_OPEN", "KIND_DEMO"],
      640,
    ]);
    expect([l.origin!.tx, ...l.hops.map((x) => x.tx), l.callback!.tx, l.ack!.tx]).toEqual([
      h("b1"),
      h("2a"),
      h("2b"),
      h("bc"),
      h("2c"),
    ]);
    expect(l.origin!.url).toBe(`https://sepolia.basescan.org/tx/${h("b1")}`);
    expect(l.ack!.url).toBe(`https://lasna.reactscan.net/tx/${h("2c")}`);
    expect(l.hops[0].events).toEqual(["Committed(1)", "TickContinue(1)"]);
    expect(l.callback).toMatchObject({ statusName: "Stored", from: RELAYER, to: PROXY, logIndex: 2 });
    expect(l.poke).toEqual({ event: "RRPokeSkipped", reason: 7, reasonName: "SKIP_MIN_GAP" });
    expect(l.latency).toEqual({
      base: { originToCallbackSec: 1, originToCallbackBlocks: 5 },
      lasna: { reactionToAckSec: 2, reactionToAckBlocks: 2, publishToAckSec: 1, publishToAckBlocks: 1 },
      crossChain: { pingToAckSec: 2, originToReactionSec: 0, publishToCallbackSec: 0, callbackToAckSec: 1 },
    });
    // Never an oversized eth_getLogs, never a block below the pruned floor.
    for (const x of w.lasna.calls.filter((k) => k.method === "eth_getLogs")) {
      const f = (x.params as any[])[0];
      expect(Number(BigInt(f.toBlock)) - Number(BigInt(f.fromBlock)) + 1).toBeLessThanOrEqual(100);
    }
    expect(
      w.base.calls
        .filter((k) => k.method === "eth_getBlockByNumber")
        .every((k) => Number(BigInt((k.params as any[])[0])) >= 4000),
    ).toBe(true);
    expect(c.ranges).toEqual({ lasna: { from: 1001, to: 1200 }, base: { from: 4610, to: 5100 } });
  });

  it("rebuilds vault B's rebalance from the flow to FR-LAB's RebalanceObserved", async () => {
    const { c } = await run();
    expect(c.rebalance).toHaveLength(1);
    const r = c.rebalance[0];
    expect(r.verified).toBe(true);
    expect(r.checks).toEqual({
      refsAgree: true,
      originOnChain: true,
      callbackRequested: true,
      callbackDelivered: true,
      ackReacted: true,
      observedByFrLab: true,
      blockOrder: true,
    });
    expect([r.arm, r.requestId, r.trigger]).toEqual(["B", REQ_ID.toString(), "vault Withdraw (flow)"]);
    expect([r.origin!.tx, r.request!.tx, r.callback!.tx, r.rrAck!.tx, r.observed!.tx]).toEqual([
      h("bf"),
      h("1a"),
      h("ba"),
      h("1b"),
      h("1c"),
    ]);
    expect(r.callback).toMatchObject({ statusName: "Executed", movedTokens: "9.673073730062980532" });
  });

  it("explains the poke skip from RR-B's state the block before, and records the gate change", async () => {
    const { c } = await run();
    expect(c.skips).toHaveLength(1);
    expect(c.skips[0]).toMatchObject({
      epoch: 1,
      reasonName: "SKIP_MIN_GAP",
      minGapHolds: true,
      rrB: {
        readAtBlock: 1101,
        minGapBlocks: 665,
        sentAt: 1050,
        gapEndBlock: 1715,
        blocksSinceRun: 52,
        blocksShort: 613,
      },
      lastRun: {
        requestId: REQ_ID.toString(),
        tx: h("1a"),
        block: 1050,
        trigger: "vault Withdraw (flow)",
        status: "Executed",
      },
    });
    expect(c.gate).toHaveLength(1);
    expect(c.gate[0]).toMatchObject({
      from: "CLOSED",
      to: "CALIBRATED",
      reason: "OK",
      tick: 1,
      block: 1101,
      publishEpoch: 1,
    });
    expect(c.gate[0].coverage).toBeCloseTo(0.879, 3);
    expect(c.gate[0].ratio).toBeCloseTo(0.982, 3);
  });

  it("checks the tape against the committed hashes and the PreRegistry, and counts what the driver applied", async () => {
    const { c } = await run();
    const t = c.tape;
    expect(t.committed).toMatchObject({
      tapeHashMatches: true,
      tapeHashInPreRegistry: null,
      scheduleHashMatches: true,
      scheduleHashInPreRegistry: 1,
      probeScheduleHashInPreRegistry: 2,
    });
    expect(t.closed).toMatchObject({ hashMatches: true, frames: 1, ticks: 1, tx: h("bz") });
    expect(t.attested).toMatchObject({ scheduleMatches: true, scheduleHash: SCHEDULE });
    expect(t.counts["re-emitted Morpho Supply"]).toBe(1);
    expect(t.reemitted).toEqual({ logs: 1, sumOfFrameNReemitted: 1, sumOfFrameNLogs: 2 });
    expect([t.itemsApplied, t.driverTxs, t.firstTx!.tx, t.lastTx!.tx, t.sender]).toEqual([
      2,
      5,
      h("be"),
      h("bz"),
      DEPLOYER,
    ]);
    expect(t.probe.scheduleSealed).toMatchObject({ matchesCommitted: true, count: 18 });
  });

  it("measures the cost on both chains: lREACT by balance minus debt (top-ups apart), Base ETH by balance and fees", async () => {
    const { c } = await run();
    const l = c.cost.lreact as Record<string, Record<string, unknown>>;
    expect(l.frLab).toMatchObject({
      spentLockToRunEnd: "0.102",
      spentLockToHead: "0.2",
      topUpsSeen: "0",
      atRunEnd: { block: 1102 },
    });
    // RR-A's top-up of 1 lands in the 1,102-1,150 interval, which also spent 0.0048: the two net there.
    expect(l.rrA).toMatchObject({ spentLockToHead: "0.0152", topUpsSeen: "0.9952" });
    expect(c.cost.frLabReactionTxs).toMatchObject({ txs: 4, gasUsed: "400000" });
    expect(c.cost.base).toMatchObject({
      deployer: DEPLOYER,
      fromBlock: 4999,
      toBlock: 5020,
      txsSent: 5,
      driverTxs: 5,
      feesEqualBalanceDrop: true,
    });
  });

  it("picks the verified full loops for the README and renders the record", async () => {
    const { c } = await run();
    expect(c.showcase.map((s) => s.kind)).toEqual(["rebalance", "publish"]); // by time of origin
    expect(c.showcase[1].label).toContain("gate-open publish: TierChanged CLOSED -> CALIBRATED");
    expect(c.showcase[1].legs.map((x) => x.role)).toEqual([
      "origin",
      "reaction (hop A)",
      "publish (hop B)",
      "callback",
      "ack",
    ]);
    const { json, traceJsonl } = render(c, { label: "On-chain, Mini (DEMO)" });
    const rec = JSON.parse(json);
    expect(rec.label).toBe("On-chain, Mini (DEMO)");
    expect(rec.events.map((e: { event: string }) => e.event)).toEqual([
      "RebalanceObserved",
      "Committed",
      "TickContinue",
      "Scored",
      "TierChanged",
      "PublishRequested",
      "AckReceived",
      "RRPokeSkipped",
    ]);
    expect(rec.events[1]).toMatchObject({
      block: 1100,
      tx: h("2a"),
      logIndex: 0,
      ts: 1_001_100,
      args: { tick: "1", committed: [word(7), word(8), word(9)] },
    });
    expect(rec.reactions).toHaveLength(6);
    expect(rec.reactions.find((r: { tx: string }) => r.tx === h("2b")).reactedTo).toMatchObject({
      chainId: LASNA,
      tx: h("2a"),
      event: "TickContinue",
    });
    expect(rec.summary).toMatchObject({ publishLoopsVerified: 1, rebalanceLoopsVerified: 1, frLabEvents: 8 });
    const lines = traceJsonl
      .trim()
      .split("\n")
      .map((x) => JSON.parse(x));
    expect(lines).toHaveLength(8);
    expect(traceHash(lines.map((x) => ev(x.event, x.topics, x.data))).hash).toBe(rec.trace.traceHash);
  });

  it("does not verify a callback whose payload differs from the request", async () => {
    const { c } = await run({ payload: true });
    expect(c.publish[0].checks.callbackDelivered).toBe(false);
    expect(c.publish[0].verified).toBe(false);
    expect(c.showcase.map((s) => s.kind)).toEqual(["rebalance"]);
  });

  it("does not verify a reaction whose receipt names another log than its input", async () => {
    const { c } = await run({ ref: true });
    expect(c.publish[0].checks.refsAgree).toBe(false);
    expect(c.publish[0].verified).toBe(false);
  });

  it("finds the first block at a time without reading below what it needs", async () => {
    const chain = new ScriptedChain(10_000, (b) => 1_000 + Math.floor(b / 4), 50_000, 8_000);
    const r = new Reader(chain.client(), BASE, 50_000n);
    expect(await blockAtTime(r, 3_400)).toBe(9_600n);
    expect(await blockAtTime(r, 99_999)).toBe(10_001n); // after the head
    expect(
      chain.calls.every((k) => k.method !== "eth_getBlockByNumber" || Number(BigInt((k.params as any[])[0])) >= 8_000),
    ).toBe(true);
  });
});
