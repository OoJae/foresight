// Read-only record of the Mini on chain (O4; DEMO, kind 2, no claims; label "On-chain, Mini (DEMO)"). The tape is a
// REPLAY of Ethereum mainnet (KelpDAO ticks 250-370) driven on Base Sepolia at 1x by tape/driver.ts: NOT live.
//
// It rebuilds, from Lasna and Base Sepolia alone, every loop of the run with the transaction hash of each leg:
//
//   publish loop  Base Sepolia  TapeDriver.advance()            TapeTick(tapeId, T)                      origin
//                 Lasna         FR-LAB react(), hop A           Committed(T), TickContinue(T, hop B)     reaction
//                 Lasna         FR-LAB react(), hop B           PublishRequested(epoch) + the system contract's
//                                                               CallbackRequest(84532, FR-LAB, store, setForecast)
//                 Base Sepolia  CallbackProxy.deliverCallback   ForecastStore.ForecastAck(FR-LAB, epoch)  callback
//                 Lasna         FR-LAB react()                  AckReceived(epoch) [+ RRPoked / RRPokeSkipped]
//   rebalance     Base or Lasna the RR's trigger (vault flow, Cron, an earlier ack, or FR-LAB's poke)    origin
//                 Lasna         RR react()                      RebalanceRequested(84532, vault, requestId) reaction
//                 Base Sepolia  CallbackProxy.deliverCallback   ReactiveAllocator.RebalanceProcessed      callback
//                 Lasna         RR react(); FR-LAB react()      AckReceived(requestId); RebalanceObserved (vault B)
//
// How the legs are joined (no guessing by time): a Lasna reaction transaction's receipt carries `refChainId`, `refTx`
// and `refEventIndex` (the log it reacted to), and its input carries the same LogRecord (chainId, emitter, topics,
// block, tx hash, log index), so each reaction names its cause exactly; both are read and must agree. A callback is
// matched to its request by the payload: the Base transaction's `deliverCallback(version, config)` must equal the
// Lasna CallbackRequest's config except for the first payload argument, which the network fills with the requesting
// contract (0 on Lasna, FR-LAB or the RR on Base). Every origin the Lasna side names is checked against Base's own
// receipt (that log, at that index, from that emitter). A loop is `verified` only when every check holds.
//
// Latency: block timestamps, 1 s resolution. Legs that cross chains compare two chains' clocks (Lasna and Base
// Sepolia); publish -> ack is also given on Lasna's clock alone and in Lasna blocks.
//
// It also records every FR-LAB event after `lockConfig` (decoded with out/ForesightReactive.sol's ABI when built), the
// reaction behind each, the three RRPokeSkipped with RR-B's state at that block, the tape's open, close and attest
// against the committed hashes (reports/mini/tape.json; PreRegistry entries), the cost on both chains, and FR-LAB's
// trace hash recomputed (as reports/tmp/mini-trace/trace.mts: ConfigLocked left out, AckReceived reduced to its
// status) next to the Foundry rehearsal's (reports/mini/mini.json, fr-lab-trace.jsonl).
//
// Every value is eth_getLogs, eth_getTransactionReceipt, eth_getTransactionByHash, eth_getBlockByNumber, eth_getBalance,
// eth_getTransactionCount or eth_call; nothing is signed or sent. Logs are read in spans of at most 30,000 blocks on
// Lasna and 50,000 on Base Sepolia (ops/loops.ts LOG_RANGE).
//
// Usage:
//   npx tsx ops/mini_loops.ts [--lasna https://lasna-rpc.rnk.dev] [--base https://base-sepolia-rpc.publicnode.com]
//     [--lock 9870744] [--lasna-to <block>] [--base-from <block>] [--base-to <block>] [--no-fees] [--concurrency 6]
//     [--json reports/mini-onchain.json] [--trace reports/mini-onchain-trace.jsonl]
//     [--replay-summary reports/mini-replay/summary.json]
//
// The record's note gives O4's acceptance first; why it missed is read from the record and, post hoc, from P4's clock
// replay summary when that file is present (o4Note). The run's ranges, to rewrite the same record:
//   --lasna-to 9887329 --base-from 66986251 --base-to 67076367

import { existsSync, readFileSync, writeFileSync } from "node:fs";
import {
  createPublicClient,
  decodeAbiParameters,
  decodeEventLog,
  decodeFunctionData,
  encodeAbiParameters,
  encodeFunctionData,
  formatEther,
  http,
  keccak256,
  parseAbi,
  toEventSelector,
  type Abi,
  type Address,
  type Hex,
  type PublicClient,
} from "viem";

import { isMain } from "../tape/tapelib.ts";
import { LOG_RANGE, STATUS, logsChunked } from "./loops.ts";

/* ------------------------------------------------------------------------------------------------------ constants */

export const LASNA = 5_318_007;
export const BASE = 84_532;
export const CHAIN_NAME: Record<number, string> = { [LASNA]: "Lasna", [BASE]: "Base Sepolia" };
export const TX_URL: Record<number, string> = {
  [LASNA]: "https://lasna.reactscan.net/tx/",
  [BASE]: "https://sepolia.basescan.org/tx/",
};
export const txUrl = (chainId: number, hash: string) => `${TX_URL[chainId] ?? `chain ${chainId}: `}${hash}`;

/** The Reactive system contract (Lasna): CallbackRequest, `debt(address)`, and the `to` of every reaction tx. */
export const SYSTEM: Address = "0x8888888888888888888888888888888888888888";
/** Cron ticks are logs of this address on Reactive Network itself. */
export const CRON_EMITTER: Address = "0x0000000000000000000000000000000000fffFfF";

/** FR's publish triggers (FRStorage P_*: bits 0..5) and publish flags (ForesightTypes FLAG_*; kind in bits 3..4). */
export const TRIGGER_BITS = ["DELTA", "TIER", "WIND", "HEARTBEAT", "STATUS", "RESEND"] as const;
export const FLAG_BITS: [number, string][] = [
  [1, "GATE_OPEN"],
  [2, "PREPOSITION"],
  [4, "WIND_DOWN"],
  [32, "KEEPER"],
];
export const KINDS = ["MAIN_FORWARD", "TAPE", "DEMO", "TAPE_TEST"] as const;
export const ACK_STATUS = ["Stored", "Cleared", "Stale", "Clamped", "Malformed"] as const;
export const TIER = ["CLOSED", "CALIBRATED", "EARNED"] as const;
export const TIER_REASON = ["OK", "INTEGRITY", "NO_EVIDENCE", "INFERIOR", "MISCALIBRATED", "EVIDENCE", "EVIDENCE_LOST"];
/** FR's `_poke` skip reasons (FRStorage SKIP_*). */
export const SKIP_REASON: Record<number, string> = {
  1: "SKIP_NOT_SET",
  2: "SKIP_READ_FAILED",
  3: "SKIP_RR_PAUSED",
  4: "SKIP_IN_FLIGHT",
  5: "SKIP_FAILURES",
  6: "SKIP_ATTEMPTS",
  7: "SKIP_MIN_GAP",
  8: "SKIP_POKE_FAILED",
};
export const HOP_B = 1n;

export const triggerNames = (t: number) => TRIGGER_BITS.filter((_, i) => (t >> i) & 1);
export const flagNames = (f: number) => [
  ...FLAG_BITS.filter(([b]) => f & b).map(([, n]) => n),
  `KIND_${KINDS[(f >> 3) & 3]}`,
];

/* ----------------------------------------------------------------------------------------------------------- ABIs */

/** FR's runtime events (src/reactive/IForesightReactive.sol). `main` decodes with out/ForesightReactive.sol's ABI when
 * it is built; the tests check that every selector here is in it. */
export const FR_EVENTS = parseAbi([
  "event TrainStep(uint64 indexed tick, uint8 labels, bytes32 weightsHash)",
  "event Scored(uint64 indexed tick, uint8 indexed slot, uint8 kind, uint64 y, uint256 committed, bool covered)",
  "event TierChanged(uint8 from, uint8 to, uint8 reason, uint64 ratio, uint64 coverage, int64 eMin)",
  "event PublishRequested(uint64 indexed epoch, uint8 flags, uint32 ttl, uint8 trigger)",
  "event PublishFailed(uint64 indexed epoch)",
  "event AckReceived(uint64 indexed epoch, uint8 status, uint64 landedAtMs, uint64 latencyBlocks)",
  "event LateAck(uint64 indexed epoch, uint8 status)",
  "event PublishTimedOut(uint64 indexed epoch, uint8 timeouts)",
  "event PublishStalled(uint8 timeouts, uint32 backoffTicks)",
  "event RRPoked(uint64 indexed epoch)",
  "event RRPokeSkipped(uint64 indexed epoch, uint8 reason)",
  "event MirrorDrift(uint64 indexed tick, bytes32 indexed id, uint128 mirrorTsa, uint128 mirrorTba, uint128 truthTsa, uint128 truthTba)",
  "event ReorgSuspected(uint256 indexed chainId, uint64 blockNumber, uint32 logIndex, uint64 oldHashLow, uint64 newHashLow)",
  "event LabelDropped(uint64 indexed tick, bytes32 indexed id, uint8 reason)",
  "event IntegrityStrike(uint64 indexed tick, uint8 cause, uint64 holdUntil)",
  "event RebalanceObserved(uint64 indexed requestId, uint8 status, uint256 moved)",
  "event ReactFailed(uint8 indexed route, bytes4 reason)",
  "event Committed(uint64 indexed tick, uint256[] committed)",
  "event EnsembleStep(uint64 indexed tick, uint256[] hx)",
  "event TickContinue(uint64 indexed tick, uint8 indexed hop, uint256 arg)",
  "event LearnLost(uint64 indexed tick)",
  "event ConfigLocked(bytes32 tierParamsHash, bytes32 modelParamsHash, bytes32 stateHash)",
]);

export const DRIVER_EVENTS = parseAbi([
  "event TapeOpened(bytes32 indexed tapeId, uint256 indexed srcChainId, address indexed srcMorpho, uint64 fromBlock, uint64 toBlock, uint64 fromTime, uint32 tickSeconds, bytes32 tapeHash, uint8 flags, string label, uint256[] snapshot)",
  "event TapeTick(bytes32 indexed tapeId, uint64 indexed tickNo, uint64 tapeTime, uint256[] truth)",
  "event TapeFrame(uint64 indexed seq, uint64 indexed srcBlock, bytes32 indexed srcTxHash, uint64 tapeTime, uint32 nLogs, uint32 nReemitted)",
  "event TapeAction(uint64 indexed seq, bytes32 indexed srcTxHash, uint8 indexed kind, uint8 market, uint256 requested, uint256 served)",
  "event MirrorDrift(bytes32 indexed tapeId, uint64 indexed tickNo, uint8 role, uint256 mirrorTsa, uint256 mirrorTba, uint256 truthTsa, uint256 truthTba)",
  "event TapeTracking(bytes32 indexed tapeId, uint64 indexed tickNo, uint256[4] errWad)",
  "event TrackingBreach(bytes32 indexed tapeId, uint64 indexed tickNo, uint8 triplet, uint256 errWad)",
  "event CarveOutShort(uint8 indexed market, uint256 tsa, uint256 tba, uint256 targetTsa, uint256 targetTba)",
  "event TapeClosed(bytes32 indexed tapeId, bytes32 runningHash, bool hashMatches, uint64 frames, uint64 logs, uint64 ticks)",
  "event TapeAttested(bytes32 indexed tapeId, bytes32 scheduleHash, bool scheduleMatches)",
  "event ExpectedScheduleSet(bytes32 scheduleHash)",
  "event ClockShifted(uint64 seconds_, uint64 clockOffset)",
  "event HookFailed(address indexed hook, bytes reason)",
]);

export const STORE_EVENTS = parseAbi([
  "event ForecastAck(address indexed rc, uint64 indexed epoch, uint8 status, uint64 landedAtMs, uint8 flags, bytes32 modelTag, (bytes32 id, uint128 totalSupplyAssets, uint128 totalBorrowAssets)[] states)",
  "event KeeperPoked(address indexed source, address indexed allocator, address indexed vault, bool success, uint8 status)",
]);

export const ALLOC_EVENTS = parseAbi([
  "event RebalanceProcessed(address indexed vault, uint64 indexed requestId, uint8 status, uint256 moved, bytes reason)",
]);

export const RR_EVENTS = parseAbi([
  "event RebalanceRequested(uint256 indexed chainId, address indexed vault, uint64 indexed requestId)",
  "event AckReceived(uint256 indexed chainId, address indexed vault, uint64 indexed requestId, uint8 status)",
  "event RequestTimedOut(uint256 indexed chainId, address indexed vault, uint64 indexed requestId)",
  "event RetriesExhausted(uint256 indexed chainId, address indexed vault, uint8 attempts)",
]);

export const PROBE_EVENTS = parseAbi([
  "event WithdrawAttempt(uint256 indexed requestId, uint8 indexed arm, uint64 tapeTime, uint256 assets, bool ok, bytes4 err)",
  "event WithdrawServed(uint256 indexed requestId, uint8 indexed arm, uint64 scheduledAt, uint64 servedAt, uint256 assets, uint32 attempts)",
  "event Funded(uint8 indexed arm, address indexed vault, uint256 assets, uint256 shares)",
  "event ScheduleAppended(uint256 from, uint256 count)",
  "event ScheduleSealed(bytes32 hash, uint256 count, uint256 totalAssets)",
  "event VaultsSet(address a, address c2, address b, address d)",
  "event RecorderSet(address recorder)",
  "event RecorderFailed(bytes reason)",
]);

/** VaultV2 flows (the team RR's triggers: ReallocationReactive VAULT_DEPOSIT_TOPIC / VAULT_WITHDRAW_TOPIC). */
export const VAULT_EVENTS = parseAbi([
  "event Deposit(address indexed sender, address indexed onBehalf, uint256 assets, uint256 shares)",
  "event Withdraw(address indexed sender, address indexed receiver, address indexed onBehalf, uint256 assets, uint256 shares)",
]);

/** Morpho Blue's market events: the driver re-emits a frame's mainnet Morpho logs (TapeFrame.nReemitted). */
export const MORPHO_EVENTS = parseAbi([
  "event Supply(bytes32 indexed id, address indexed caller, address indexed onBehalf, uint256 assets, uint256 shares)",
  "event Withdraw(bytes32 indexed id, address caller, address indexed onBehalf, address indexed receiver, uint256 assets, uint256 shares)",
  "event Borrow(bytes32 indexed id, address caller, address indexed onBehalf, address indexed receiver, uint256 assets, uint256 shares)",
  "event Repay(bytes32 indexed id, address indexed caller, address indexed onBehalf, uint256 assets, uint256 shares)",
  "event SupplyCollateral(bytes32 indexed id, address indexed caller, address indexed onBehalf, uint256 assets)",
  "event WithdrawCollateral(bytes32 indexed id, address caller, address indexed onBehalf, address indexed receiver, uint256 assets)",
  "event Liquidate(bytes32 indexed id, address indexed caller, address indexed borrower, uint256 repaidAssets, uint256 repaidShares, uint256 seizedAssets, uint256 badDebtAssets, uint256 badDebtShares)",
  "event AccrueInterest(bytes32 indexed id, uint256 prevBorrowRate, uint256 interest, uint256 feeShares)",
]);

export const SYSTEM_ABI = parseAbi([
  "event CallbackRequest(uint256 indexed chainId_, address indexed sender_, address indexed recipient_, uint8 version_, bytes configuration_)",
  "function debt(address) view returns (uint256)",
  "function deliverCallback(uint8 version_, bytes config_)",
]);

export const PAYLOAD_ABI = parseAbi([
  "function setForecast(address rvmId, uint64 epoch, uint32 ttl, uint8 flags, bytes32[] ids, uint64[] q90, bytes32 modelTag)",
  "function rebalance(address rvmId, address vault, uint64 requestId)",
]);

export const RR_VIEW = parseAbi([
  "function vaultInfo(uint256 chainId, address vault) view returns ((uint64 minGapBlocks, uint64 ackTimeoutBlocks, uint64 heartbeatBlocks, uint8 maxAttempts, uint64 callbackGasLimit, uint256 minFlowAssets) params, (bool dirty, uint8 attempts, uint8 failures, bool ranLate, uint64 inFlight, uint64 sentAt, uint64 lastHeartbeat, uint64 timedOut) state, bytes32[] watches)",
]);

export const REGISTRY_VIEW = parseAbi([
  "function count() view returns (uint256)",
  "function entry(uint256 index) view returns ((bytes32 kind, bytes32 hash, uint64 blockNumber, uint64 timestamp, bool futureBlock))",
]);

const sel = (abi: Abi, name: string) => {
  const e = abi.find((x) => x.type === "event" && x.name === name);
  if (!e || e.type !== "event") throw new Error(`no event ${name}`);
  return toEventSelector(e);
};
export const TOPIC = {
  tapeTick: sel(DRIVER_EVENTS, "TapeTick"),
  forecastAck: sel(STORE_EVENTS, "ForecastAck"),
  processed: sel(ALLOC_EVENTS, "RebalanceProcessed"),
  tickContinue: sel(FR_EVENTS, "TickContinue"),
  callbackRequest: sel(SYSTEM_ABI, "CallbackRequest"),
  vaultWithdraw: sel(VAULT_EVENTS, "Withdraw"),
  vaultDeposit: sel(VAULT_EVENTS, "Deposit"),
} as const;

/** Cron topics (ReallocationReactive CRON*_TOPIC). */
export const CRON_TOPICS: Record<string, string> = {
  "0xf02d6ea5c22a71cffe930a4523fcb4f129be6c804db50e4202fb4e0b07ccb514": "Cron1",
  "0x04463f7c1651e6b9774d7f85c85bb94654e3c46ca79b0c16fb16d4183307b687": "Cron10",
  "0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70": "Cron100",
  "0xe20b31294d84c3661ddc8f423abb9c70310d0cf172aa2714ead78029b325e3f4": "Cron1000",
  "0xd214e1d84db704ed42d37f538ea9bf71e44ba28bc1cc088b2f5deca654677a56": "Cron10000",
};

/** topic0 -> event name, for naming what a reaction reacted to. */
export const TOPIC_NAMES: Record<string, string> = (() => {
  const out: Record<string, string> = { ...CRON_TOPICS };
  for (const x of MORPHO_EVENTS) out[toEventSelector(x)] = `Morpho ${x.name}`;
  for (const abi of [FR_EVENTS, DRIVER_EVENTS, STORE_EVENTS, ALLOC_EVENTS, RR_EVENTS, VAULT_EVENTS] as Abi[]) {
    for (const x of abi) if (x.type === "event") out[toEventSelector(x)] ??= x.name;
  }
  out[TOPIC.vaultWithdraw] = "vault Withdraw";
  out[TOPIC.vaultDeposit] = "vault Deposit";
  return out;
})();

/* ------------------------------------------------------------------------------------------------- raw RPC shapes */

export interface RawLog {
  address: Address;
  topics: Hex[];
  data: Hex;
  blockNumber: Hex;
  transactionHash: Hex;
  logIndex: Hex;
  blockTimestamp?: Hex;
}
export interface RawReceipt {
  transactionHash: Hex;
  blockNumber: Hex;
  from: Address;
  to: Address | null;
  status: Hex;
  gasUsed: Hex;
  effectiveGasPrice?: Hex;
  /** OP-stack chains (Base): the L1 data fee, paid on top of gasUsed x price. */
  l1Fee?: Hex;
  logs: RawLog[];
  /** Reactive Network receipts: the log the reaction reacted to. */
  refChainId?: Hex;
  refTx?: Hex;
  refEventIndex?: Hex;
}
export interface RawTx {
  hash: Hex;
  from: Address;
  to: Address | null;
  input: Hex;
  blockNumber: Hex;
  blockTimestamp?: Hex;
}

const hex = (n: bigint | number) => `0x${BigInt(n).toString(16)}` as Hex;
const num = (h: Hex | undefined) => (h === undefined ? 0 : Number(BigInt(h)));
const big = (h: Hex | undefined) => (h === undefined ? 0n : BigInt(h));
export const same = (a?: string | null, b?: string | null) => !!a && !!b && a.toLowerCase() === b.toLowerCase();
export const word = (x: bigint | number | string) => `0x${BigInt(x).toString(16).padStart(64, "0")}` as Hex;
const key = (h: string) => h.toLowerCase();
const utc = (ts?: number) => (ts === undefined ? undefined : new Date(ts * 1000).toISOString().replace(".000Z", "Z"));

/** bigint -> string, recursively (JSON). */
export function plain(v: unknown): unknown {
  if (typeof v === "bigint") return v.toString();
  if (Array.isArray(v)) return v.map(plain);
  if (v instanceof Map) return Object.fromEntries([...v].map(([k, x]) => [String(k), plain(x)]));
  if (v && typeof v === "object") {
    const o: Record<string, unknown> = {};
    for (const [k, x] of Object.entries(v)) if (x !== undefined) o[k] = plain(x);
    return o;
  }
  return v;
}

/* --------------------------------------------------------------------------------------------------------- reader */

/** One chain's read-only RPC: raw requests (Reactive receipts keep their ref fields), bounded concurrency, caches. */
export class Reader {
  private active = 0;
  private waiting: (() => void)[] = [];
  private receipts = new Map<string, Promise<RawReceipt>>();
  private txs = new Map<string, Promise<RawTx>>();
  private blocks = new Map<number, Promise<number>>();
  calls = 0;

  constructor(
    readonly client: PublicClient,
    readonly chainId: number,
    readonly logRange: bigint,
    readonly concurrency = 6,
  ) {}

  async rpc<T>(method: string, params: unknown[]): Promise<T> {
    while (this.active >= this.concurrency) await new Promise<void>((r) => this.waiting.push(r));
    this.active++;
    this.calls++;
    try {
      return (await this.client.request({ method, params } as never)) as T;
    } finally {
      this.active--;
      this.waiting.shift()?.();
    }
  }

  async head(): Promise<bigint> {
    return BigInt(await this.rpc<Hex>("eth_blockNumber", []));
  }

  /** Every log of `address` in [from, to], in block and log order, in spans of at most `logRange` blocks. */
  async logs(address: Address, from: bigint, to: bigint): Promise<RawLog[]> {
    const got = await logsChunked(
      (f, t) => this.rpc<RawLog[]>("eth_getLogs", [{ address, fromBlock: hex(f), toBlock: hex(t) }]),
      from,
      to,
      this.logRange,
    );
    return got.sort((a, b) => num(a.blockNumber) - num(b.blockNumber) || num(a.logIndex) - num(b.logIndex));
  }

  receipt(hash: Hex): Promise<RawReceipt> {
    let p = this.receipts.get(key(hash));
    if (!p) {
      p = this.rpc<RawReceipt | null>("eth_getTransactionReceipt", [hash]).then((r) => {
        if (!r) throw new Error(`${CHAIN_NAME[this.chainId]}: no receipt for ${hash}`);
        for (const l of r.logs)
          if (l.blockTimestamp && big(l.blockTimestamp) > 0n) this.seed(num(r.blockNumber), num(l.blockTimestamp));
        return r;
      });
      this.receipts.set(key(hash), p);
    }
    return p;
  }

  tx(hash: Hex): Promise<RawTx> {
    let p = this.txs.get(key(hash));
    if (!p) {
      p = this.rpc<RawTx | null>("eth_getTransactionByHash", [hash]).then((t) => {
        if (!t) throw new Error(`${CHAIN_NAME[this.chainId]}: no transaction ${hash}`);
        if (t.blockTimestamp && big(t.blockTimestamp) > 0n) this.seed(num(t.blockNumber), num(t.blockTimestamp));
        return t;
      });
      this.txs.set(key(hash), p);
    }
    return p;
  }

  private seed(block: number, ts: number) {
    if (!this.blocks.has(block)) this.blocks.set(block, Promise.resolve(ts));
  }

  /** The block's timestamp (seconds). */
  ts(block: bigint | number): Promise<number> {
    const b = Number(block);
    let p = this.blocks.get(b);
    if (!p) {
      p = this.rpc<{ timestamp: Hex } | null>("eth_getBlockByNumber", [hex(b), false]).then((x) => {
        if (!x) throw new Error(`${CHAIN_NAME[this.chainId]}: no block ${b}`);
        return num(x.timestamp);
      });
      this.blocks.set(b, p);
    }
    return p;
  }

  async balance(address: Address, block: bigint): Promise<bigint> {
    return BigInt(await this.rpc<Hex>("eth_getBalance", [address, hex(block)]));
  }

  async nonce(address: Address, block: bigint): Promise<number> {
    return num(await this.rpc<Hex>("eth_getTransactionCount", [address, hex(block)]));
  }

  call(to: Address, data: Hex, block: bigint): Promise<Hex> {
    return this.rpc<Hex>("eth_call", [{ to, data }, hex(block)]);
  }
}

/**
 * The first block whose timestamp is at least `ts`: gallops back from `hi` (the head) until a block is older, then
 * bisects, so it never reads below what it needs (pruned nodes refuse old blocks).
 */
export async function blockAtTime(r: Reader, ts: number, hi?: bigint): Promise<bigint> {
  let top = hi ?? (await r.head());
  if ((await r.ts(top)) < ts) return top + 1n;
  let lo = 0n;
  for (let step = 1024n; top > 0n; step *= 2n) {
    const cand = top > step ? top - step : 0n;
    if ((await r.ts(cand)) < ts) {
      lo = cand + 1n;
      break;
    }
    top = cand;
  }
  while (lo < top) {
    const mid = (lo + top) / 2n;
    if ((await r.ts(mid)) >= ts) top = mid;
    else lo = mid + 1n;
  }
  return lo;
}

/* ------------------------------------------------------------------------------------------------------- decoding */

export interface Ev {
  address: Address;
  block: number;
  logIndex: number;
  tx: Hex;
  topics: Hex[];
  data: Hex;
  name: string;
  args: Record<string, unknown>;
}

/** Decodes logs with `abi`; a log it cannot decode keeps `name` "unknown" and its raw topics and data. */
export function decodeLogs(abi: Abi, logs: RawLog[]): Ev[] {
  return logs.map((l) => {
    let name = "unknown";
    let args: Record<string, unknown> = {};
    try {
      const d = decodeEventLog({ abi, topics: l.topics as [Hex, ...Hex[]], data: l.data });
      name = d.eventName ?? "unknown";
      args = (d.args ?? {}) as Record<string, unknown>;
    } catch {
      /* not one of `abi`'s events */
    }
    return {
      address: l.address,
      block: num(l.blockNumber),
      logIndex: num(l.logIndex),
      tx: l.transactionHash,
      topics: l.topics,
      data: l.data,
      name,
      args,
    };
  });
}

/** The LogRecord a reaction transaction delivered (IReactive.LogRecord, after the reactive contract's address). */
export interface LogRecordView {
  chainId: number;
  contract: Address;
  topics: [Hex, Hex, Hex, Hex];
  data: Hex;
  blockNumber: number;
  opCode: number;
  blockHash: Hex;
  txHash: Hex;
  logIndex: number;
}

export const LOG_RECORD = {
  type: "tuple",
  components: [
    { name: "chainId", type: "uint256" },
    { name: "contractAddress", type: "address" },
    { name: "topic0", type: "uint256" },
    { name: "topic1", type: "uint256" },
    { name: "topic2", type: "uint256" },
    { name: "topic3", type: "uint256" },
    { name: "data", type: "bytes" },
    { name: "blockNumber", type: "uint256" },
    { name: "opCode", type: "uint256" },
    { name: "blockHash", type: "uint256" },
    { name: "txHash", type: "uint256" },
    { name: "logIndex", type: "uint256" },
  ],
} as const;

/** The reaction tx's input (`to` the system contract, selector 0xcebbda8d): (reactive contract, LogRecord). */
export function decodeReactInput(input: Hex): { target: Address; record: LogRecordView } | undefined {
  if (input.length < 10) return undefined;
  try {
    const [target, r] = decodeAbiParameters([{ type: "address" }, LOG_RECORD], `0x${input.slice(10)}`);
    return {
      target,
      record: {
        chainId: Number(r.chainId),
        contract: r.contractAddress,
        topics: [word(r.topic0), word(r.topic1), word(r.topic2), word(r.topic3)],
        data: r.data,
        blockNumber: Number(r.blockNumber),
        opCode: Number(r.opCode),
        blockHash: word(r.blockHash),
        txHash: word(r.txHash),
        logIndex: Number(r.logIndex),
      },
    };
  } catch {
    return undefined;
  }
}

/** ISystemContract.CallbackConfiguration_V_1_0. */
export interface CallbackCfg {
  version: number;
  chainId: bigint;
  recipient: Address;
  gasLimit: bigint;
  payload: Hex;
}

export const CALLBACK_CFG = {
  type: "tuple",
  components: [
    { name: "chainId", type: "uint256" },
    { name: "recipient", type: "address" },
    { name: "gasLimit", type: "uint64" },
    { name: "payload", type: "bytes" },
  ],
} as const;

export function decodeConfig(version: number, config: Hex): CallbackCfg {
  const [c] = decodeAbiParameters([CALLBACK_CFG], config);
  return { version, chainId: c.chainId, recipient: c.recipient, gasLimit: c.gasLimit, payload: c.payload };
}

/** The system contract's CallbackRequest logs in a Lasna receipt. */
export function callbackRequests(rc: RawReceipt): { sender: Address; logIndex: number; cfg: CallbackCfg }[] {
  const out: { sender: Address; logIndex: number; cfg: CallbackCfg }[] = [];
  for (const l of rc.logs) {
    if (!same(l.address, SYSTEM) || l.topics[0] !== TOPIC.callbackRequest) continue;
    try {
      const d = decodeEventLog({ abi: SYSTEM_ABI, topics: l.topics as [Hex, ...Hex[]], data: l.data });
      if (d.eventName !== "CallbackRequest") continue;
      const a = d.args as { sender_: Address; version_: number; configuration_: Hex };
      out.push({ sender: a.sender_, logIndex: num(l.logIndex), cfg: decodeConfig(a.version_, a.configuration_) });
    } catch {
      /* not decodable: skipped */
    }
  }
  return out;
}

/** The Base callback tx's `deliverCallback(version, config)` (CallbackProxy, selector 0x8d1f0fa1). */
export function decodeDelivered(input: Hex): CallbackCfg | undefined {
  try {
    const d = decodeFunctionData({ abi: SYSTEM_ABI, data: input });
    if (d.functionName !== "deliverCallback") return undefined;
    const [version, config] = d.args as readonly [number, Hex];
    return decodeConfig(version, config);
  } catch {
    return undefined;
  }
}

/**
 * The delivered callback is the requested one: same version, chain, recipient, gas limit and payload, except the
 * payload's first argument, which the requester leaves 0 and the network fills with the requesting contract `rvm`.
 */
export function sameCallback(req: CallbackCfg, got: CallbackCfg, rvm: Address): boolean {
  if (req.version !== got.version || req.chainId !== got.chainId || !same(req.recipient, got.recipient)) return false;
  if (req.gasLimit !== got.gasLimit || req.payload.length !== got.payload.length || req.payload.length < 74)
    return false;
  const head = (p: Hex) => p.slice(0, 10);
  const first = (p: Hex) => p.slice(10, 74);
  const rest = (p: Hex) => p.slice(74).toLowerCase();
  return (
    head(req.payload) === head(got.payload) &&
    BigInt(`0x${first(req.payload)}`) === 0n &&
    BigInt(`0x${first(got.payload)}`) === BigInt(rvm) &&
    rest(req.payload) === rest(got.payload)
  );
}

export function decodePayload(p: Hex): { fn: string; args: readonly unknown[] } | undefined {
  try {
    const d = decodeFunctionData({ abi: PAYLOAD_ABI, data: p });
    return { fn: d.functionName, args: d.args ?? [] };
  } catch {
    return undefined;
  }
}

/* ------------------------------------------------------------------------------------------------------ reactions */

export interface Reaction {
  tx: Hex;
  block: number;
  ts?: number;
  /** The reactive contract the network called (the input's first word). */
  target?: Address;
  record?: LogRecordView;
  /** The receipt's refChainId / refTx / refEventIndex. */
  ref?: { chainId: number; tx: Hex; logIndex: number };
  /** The receipt's ref and the input's LogRecord name the same log. */
  refAgrees: boolean;
  status: number;
  gasUsed: bigint;
  feeWei: bigint;
  callbacks: { sender: Address; logIndex: number; cfg: CallbackCfg }[];
}

export function reactionOf(rc: RawReceipt, tx: RawTx): Reaction {
  const d = decodeReactInput(tx.input);
  const ref =
    rc.refTx !== undefined && rc.refChainId !== undefined
      ? { chainId: num(rc.refChainId), tx: rc.refTx, logIndex: num(rc.refEventIndex) }
      : undefined;
  const refAgrees =
    !!ref &&
    !!d &&
    ref.chainId === d.record.chainId &&
    same(ref.tx, d.record.txHash) &&
    ref.logIndex === d.record.logIndex;
  return {
    tx: rc.transactionHash,
    block: num(rc.blockNumber),
    target: d?.target,
    record: d?.record,
    ref,
    refAgrees,
    status: num(rc.status),
    gasUsed: big(rc.gasUsed),
    feeWei: big(rc.gasUsed) * big(rc.effectiveGasPrice),
    callbacks: callbackRequests(rc),
  };
}

/** A log the Base side's own receipt holds at `logIndex`, from `address`, with these leading topics. */
export function receiptHasLog(rc: RawReceipt | undefined, logIndex: number, address: Address, topics: Hex[]): boolean {
  const l = rc?.logs.find((x) => num(x.logIndex) === logIndex);
  return !!l && same(l.address, address) && topics.every((t, i) => same(l.topics[i], t));
}

/* ---------------------------------------------------------------------------------------------------------- world */

export interface Dep {
  frLab: Address;
  rrA: Address;
  rrB: Address;
  registry: Address;
  driver: Address;
  store: Address;
  allocA: Address;
  allocB: Address;
  vaultA: Address;
  vaultB: Address;
  probe: Address;
  tWETH?: Address;
}

/** Everything the loop builders read: decoded events, reactions by Lasna tx, Base receipts and inputs, timestamps. */
export interface World {
  dep: Dep;
  fr: Ev[];
  rrA: Ev[];
  rrB: Ev[];
  driver: Ev[];
  store: Ev[];
  allocA: Ev[];
  allocB: Ev[];
  lasna: Map<string, Reaction>;
  baseReceipts: Map<string, RawReceipt>;
  baseTxs: Map<string, RawTx>;
  lasnaTs: Map<number, number>;
  baseTs: Map<number, number>;
}

export interface Leg {
  role: string;
  chainId: number;
  chain: string;
  tx: Hex;
  block: number;
  ts?: number;
  utc?: string;
  url: string;
  events: string[];
}

function leg(w: World, role: string, chainId: number, tx: Hex, block: number, events: string[]): Leg {
  const ts = (chainId === LASNA ? w.lasnaTs : w.baseTs).get(block);
  return {
    role,
    chainId,
    chain: CHAIN_NAME[chainId] ?? String(chainId),
    tx,
    block,
    ts,
    utc: utc(ts),
    url: txUrl(chainId, tx),
    events,
  };
}

/** Names of the FR-LAB events a Lasna tx emitted, in log order ("Committed(12)", "PublishRequested(3)"). */
function frNames(w: World, tx: Hex): string[] {
  return w.fr
    .filter((e) => same(e.tx, tx))
    .map((e) => {
      const a = e.args as Record<string, bigint | number | undefined>;
      const id = a.tick ?? a.epoch ?? a.requestId;
      return id !== undefined ? `${e.name}(${id})` : e.name;
    });
}

const diff = (a?: number, b?: number) => (a !== undefined && b !== undefined ? b - a : undefined);
const nondecreasing = (xs: (number | undefined)[]) =>
  xs.every((x) => x !== undefined) && xs.every((x, i) => i === 0 || (x as number) >= (xs[i - 1] as number));

/**
 * Latency in three groups: on Base Sepolia's clock alone, on Lasna's clock alone (block timestamps, 1 s resolution, and
 * blocks), and across the two clocks. The cross-chain figures compare two chains' timestamps: on this run Lasna's block
 * time reads about 1 s behind Base Sepolia's for the same moment (a reaction can carry an earlier second than its
 * cause), so they are given, never checked; causality is checked by block order on each chain.
 */
export type Latency = Record<"base" | "lasna" | "crossChain", Record<string, number | undefined>>;

/* ------------------------------------------------------------------------------------------------- publish loops */

export interface PublishLoop {
  epoch: number;
  tick?: number;
  trigger: number;
  triggers: string[];
  flags: number;
  flagNames: string[];
  ttl: number;
  origin?: Leg & { logIndex: number; emitter: Address; event: string; tickNo?: number };
  hops: Leg[];
  callbackRequest?: { gasLimit: string; payload: string; epoch?: number; ttl?: number; flags?: number };
  callback?: Leg & {
    logIndex: number;
    status: number;
    statusName: string;
    landedAtMs: string;
    flags: number;
    modelTag: Hex;
    from: Address;
    to: Address | null;
  };
  ack?: Leg & { status: number; landedAtMs: string; latencyBlocks: number };
  poke?: { event: string; reason?: number; reasonName?: string };
  latency: Latency;
  checks: Record<string, boolean>;
  verified: boolean;
}

/** Walks a Lasna reaction back through FR-LAB's own TickContinue reactions to the reaction whose cause is elsewhere. */
export function hopChain(w: World, last: Reaction): Reaction[] {
  const hops = [last];
  let cur = last;
  for (let i = 0; i < 4 && cur.record?.chainId === LASNA && same(cur.record.contract, w.dep.frLab); i++) {
    const prev = w.lasna.get(key(cur.record.txHash));
    if (!prev) break;
    hops.unshift(prev);
    cur = prev;
  }
  return hops;
}

export function buildPublishLoops(w: World): PublishLoop[] {
  const { dep } = w;
  return w.fr
    .filter((e) => e.name === "PublishRequested")
    .map((pr) => {
      const a = pr.args as { epoch: bigint; flags: number; ttl: number; trigger: number };
      const epoch = Number(a.epoch);
      const checks: Record<string, boolean> = {};
      const loop: PublishLoop = {
        epoch,
        trigger: a.trigger,
        triggers: triggerNames(a.trigger),
        flags: a.flags,
        flagNames: flagNames(a.flags),
        ttl: a.ttl,
        hops: [],
        latency: { base: {}, lasna: {}, crossChain: {} },
        checks,
        verified: false,
      };
      const pub = w.lasna.get(key(pr.tx));
      if (!pub) return loop;
      const hops = hopChain(w, pub);
      const first = hops[0];
      loop.hops = hops.map((h, i) =>
        leg(
          w,
          i === hops.length - 1 ? "publish (hop B)" : i === 0 ? "reaction (hop A)" : "reaction",
          LASNA,
          h.tx,
          h.block,
          frNames(w, h.tx),
        ),
      );
      // The tick: hop B reacted to TickContinue(T, hop B).
      if (pub.record && pub.record.topics[0] === TOPIC.tickContinue) loop.tick = Number(BigInt(pub.record.topics[1]));
      checks.refsAgree = hops.every((h) => h.refAgrees && h.status === 1);
      // Hop A emitted Committed(T) and the TickContinue(T, B) that hop B names.
      const tc = hops.length >= 2 ? hops[hops.length - 1].record : undefined;
      const hopA = hops.length >= 2 ? hops[hops.length - 2] : undefined;
      checks.hopChain =
        !!tc &&
        !!hopA &&
        same(tc.contract, dep.frLab) &&
        same(tc.txHash, hopA.tx) &&
        tc.topics[0] === TOPIC.tickContinue &&
        BigInt(tc.topics[2]) === HOP_B &&
        w.fr.some((e) => same(e.tx, hopA.tx) && e.logIndex === tc.logIndex && e.name === "TickContinue") &&
        w.fr.some((e) => same(e.tx, hopA.tx) && e.name === "Committed" && Number(e.args.tick) === loop.tick);
      // Origin: hop A reacted to the TapeDriver's TapeTick(tapeId, T) on Base Sepolia.
      const o = first.record;
      if (o && o.chainId === BASE) {
        loop.origin = {
          ...leg(w, "origin", BASE, o.txHash, o.blockNumber, [`TapeTick(${Number(BigInt(o.topics[2]))})`]),
          logIndex: o.logIndex,
          emitter: o.contract,
          event: TOPIC_NAMES[o.topics[0]] ?? o.topics[0],
          tickNo: Number(BigInt(o.topics[2])),
        };
      }
      checks.originTapeTick =
        !!o &&
        o.chainId === BASE &&
        same(o.contract, dep.driver) &&
        o.topics[0] === TOPIC.tapeTick &&
        loop.tick !== undefined &&
        BigInt(o.topics[2]) === BigInt(loop.tick);
      checks.originOnBase =
        !!o &&
        receiptHasLog(w.baseReceipts.get(key(o.txHash)), o.logIndex, dep.driver, [
          TOPIC.tapeTick,
          o.topics[1],
          o.topics[2],
        ]) &&
        num(w.baseReceipts.get(key(o.txHash))?.blockNumber) === o.blockNumber;
      // The request: the system contract's CallbackRequest(84532, FR-LAB, store) with setForecast(0, epoch, ttl, flags, ...).
      const req = pub.callbacks.find(
        (c) => same(c.sender, dep.frLab) && same(c.cfg.recipient, dep.store) && c.cfg.chainId === BigInt(BASE),
      );
      const reqCall = req ? decodePayload(req.cfg.payload) : undefined;
      if (req) {
        const args =
          reqCall?.fn === "setForecast" ? (reqCall.args as readonly [Address, bigint, number, number]) : undefined;
        loop.callbackRequest = {
          gasLimit: req.cfg.gasLimit.toString(),
          payload: reqCall?.fn ?? "unknown",
          epoch: args ? Number(args[1]) : undefined,
          ttl: args ? Number(args[2]) : undefined,
          flags: args ? Number(args[3]) : undefined,
        };
      }
      checks.callbackRequested =
        !!loop.callbackRequest &&
        loop.callbackRequest.payload === "setForecast" &&
        loop.callbackRequest.epoch === epoch &&
        loop.callbackRequest.ttl === a.ttl &&
        loop.callbackRequest.flags === a.flags;
      // The callback: ForecastAck(FR-LAB, epoch) on Base, in a tx whose deliverCallback carries that request.
      const acks = w.store.filter(
        (e) => e.name === "ForecastAck" && same(e.args.rc as string, dep.frLab) && Number(e.args.epoch) === epoch,
      );
      const fa = acks[0];
      if (fa) {
        const f = fa.args as { status: number; landedAtMs: bigint; flags: number; modelTag: Hex };
        const btx = w.baseTxs.get(key(fa.tx));
        loop.callback = {
          ...leg(w, "callback", BASE, fa.tx, fa.block, [
            `setForecast -> ForecastAck(${epoch}, ${ACK_STATUS[f.status] ?? f.status})`,
          ]),
          logIndex: fa.logIndex,
          status: f.status,
          statusName: ACK_STATUS[f.status] ?? `status ${f.status}`,
          landedAtMs: f.landedAtMs.toString(),
          flags: f.flags,
          modelTag: f.modelTag,
          from: btx?.from ?? ("0x" as Address),
          to: btx?.to ?? null,
        };
        const got = btx ? decodeDelivered(btx.input) : undefined;
        checks.callbackDelivered = acks.length === 1 && !!req && !!got && sameCallback(req.cfg, got, dep.frLab);
        checks.ackFlagsMatch = f.flags === a.flags;
      } else {
        checks.callbackDelivered = false;
        checks.ackFlagsMatch = false;
      }
      // The ack: FR-LAB's AckReceived(epoch), reacting to that ForecastAck log.
      const ar = w.fr.find((e) => e.name === "AckReceived" && Number(e.args.epoch) === epoch);
      const ackR = ar ? w.lasna.get(key(ar.tx)) : undefined;
      if (ar) {
        const x = ar.args as { status: number; landedAtMs: bigint; latencyBlocks: bigint };
        loop.ack = {
          ...leg(w, "ack", LASNA, ar.tx, ar.block, frNames(w, ar.tx)),
          status: x.status,
          landedAtMs: x.landedAtMs.toString(),
          latencyBlocks: Number(x.latencyBlocks),
        };
        const poke = w.fr.find(
          (e) =>
            same(e.tx, ar.tx) && (e.name === "RRPoked" || e.name === "RRPokeSkipped") && Number(e.args.epoch) === epoch,
        );
        if (poke) {
          const reason = poke.name === "RRPokeSkipped" ? Number(poke.args.reason) : undefined;
          loop.poke = { event: poke.name, reason, reasonName: reason !== undefined ? SKIP_REASON[reason] : undefined };
        }
        checks.ackStatusMatch =
          !!loop.callback && x.status === loop.callback.status && x.landedAtMs.toString() === loop.callback.landedAtMs;
        checks.latencyBlocksMatch = Number(x.latencyBlocks) === ar.block - pub.block;
      } else {
        checks.ackStatusMatch = false;
        checks.latencyBlocksMatch = false;
      }
      checks.ackReacted =
        !!ackR &&
        !!fa &&
        ackR.refAgrees &&
        ackR.status === 1 &&
        ackR.ref?.chainId === BASE &&
        same(ackR.ref.tx, fa.tx) &&
        ackR.ref.logIndex === fa.logIndex &&
        !!ackR.record &&
        same(ackR.record.contract, dep.store) &&
        ackR.record.topics[0] === TOPIC.forecastAck &&
        BigInt(ackR.record.topics[2]) === BigInt(epoch);
      // Causality on each chain's own ledger: Lasna reaction <= publish <= ack, Base origin <= callback.
      checks.blockOrder =
        nondecreasing([...loop.hops.map((h) => h.block), loop.ack?.block]) &&
        nondecreasing([loop.origin?.block, loop.callback?.block]);
      const t = [loop.origin?.ts, loop.hops[0]?.ts, loop.hops.at(-1)?.ts, loop.callback?.ts, loop.ack?.ts];
      loop.latency = {
        base: {
          originToCallbackSec: diff(t[0], t[3]),
          originToCallbackBlocks: diff(loop.origin?.block, loop.callback?.block),
        },
        lasna: {
          reactionToAckSec: diff(t[1], t[4]),
          reactionToAckBlocks: diff(loop.hops[0]?.block, loop.ack?.block),
          publishToAckSec: diff(t[2], t[4]),
          publishToAckBlocks: diff(pub.block, loop.ack?.block),
        },
        crossChain: {
          pingToAckSec: diff(t[0], t[4]),
          originToReactionSec: diff(t[0], t[1]),
          publishToCallbackSec: diff(t[2], t[3]),
          callbackToAckSec: diff(t[3], t[4]),
        },
      };
      loop.verified = Object.values(checks).every(Boolean);
      return loop;
    });
}

/* ----------------------------------------------------------------------------------------------- rebalance loops */

export interface RebalanceLoop {
  arm: "A" | "B";
  rr: Address;
  allocator: Address;
  vault: Address;
  requestId: string;
  trigger: string;
  origin?: Leg & { logIndex: number; emitter: Address; event: string };
  request?: Leg;
  callback?: Leg & {
    logIndex: number;
    status: number;
    statusName: string;
    moved: string;
    movedTokens: string;
    reason: Hex;
  };
  rrAck?: Leg & { status: number };
  observed?: Leg & { status: number; moved: string };
  latency: Latency;
  checks: Record<string, boolean>;
  verified: boolean;
}

/** What a team RR reacted to when it sent a request. */
export function triggerOf(w: World, r: Reaction | undefined, rr: Address, vault: Address): string {
  const rec = r?.record;
  if (!r || !rec) return "unknown";
  if (r.target && same(r.target, w.dep.frLab)) return "FR-LAB poke (nested, in FR-LAB's ack reaction)";
  if (r.target && !same(r.target, rr)) return `another contract's reaction (${r.target})`;
  if (same(rec.contract, CRON_EMITTER) && CRON_TOPICS[rec.topics[0]])
    return `${CRON_TOPICS[rec.topics[0]]} (heartbeat or timeout)`;
  if (same(rec.contract, vault) && rec.topics[0] === TOPIC.vaultWithdraw) return "vault Withdraw (flow)";
  if (same(rec.contract, vault) && rec.topics[0] === TOPIC.vaultDeposit) return "vault Deposit (flow)";
  if (rec.topics[0] === TOPIC.processed) return "RebalanceProcessed ack (resend)";
  return TOPIC_NAMES[rec.topics[0]] ?? rec.topics[0];
}

export function buildRebalanceLoops(w: World): RebalanceLoop[] {
  const { dep } = w;
  const arms = [
    { arm: "A" as const, rr: dep.rrA, allocator: dep.allocA, vault: dep.vaultA, rrEv: w.rrA, alloc: w.allocA },
    { arm: "B" as const, rr: dep.rrB, allocator: dep.allocB, vault: dep.vaultB, rrEv: w.rrB, alloc: w.allocB },
  ];
  const out: RebalanceLoop[] = [];
  for (const arm of arms) {
    for (const rq of arm.rrEv.filter(
      (e) => e.name === "RebalanceRequested" && same(e.args.vault as string, arm.vault),
    )) {
      const id = rq.args.requestId as bigint;
      const r = w.lasna.get(key(rq.tx));
      const checks: Record<string, boolean> = {};
      const loop: RebalanceLoop = {
        arm: arm.arm,
        rr: arm.rr,
        allocator: arm.allocator,
        vault: arm.vault,
        requestId: id.toString(),
        trigger: triggerOf(w, r, arm.rr, arm.vault),
        request: leg(w, "reaction", LASNA, rq.tx, rq.block, [`RebalanceRequested(${id})`]),
        latency: { base: {}, lasna: {}, crossChain: {} },
        checks,
        verified: false,
      };
      const rec = r?.record;
      if (rec) {
        loop.origin = {
          ...leg(w, "origin", rec.chainId, rec.txHash, rec.blockNumber, [TOPIC_NAMES[rec.topics[0]] ?? rec.topics[0]]),
          logIndex: rec.logIndex,
          emitter: rec.contract,
          event: TOPIC_NAMES[rec.topics[0]] ?? rec.topics[0],
        };
      }
      checks.refsAgree = !!r && r.refAgrees && r.status === 1;
      // A Base origin is checked against Base's own receipt.
      checks.originOnChain =
        !!rec &&
        (rec.chainId !== BASE ||
          receiptHasLog(w.baseReceipts.get(key(rec.txHash)), rec.logIndex, rec.contract, [rec.topics[0]]));
      const req = r?.callbacks.find((c) => same(c.sender, arm.rr) && same(c.cfg.recipient, arm.allocator));
      const call = req ? decodePayload(req.cfg.payload) : undefined;
      const callArgs = call?.fn === "rebalance" ? (call.args as readonly [Address, Address, bigint]) : undefined;
      checks.callbackRequested = !!callArgs && same(callArgs[1], arm.vault) && callArgs[2] === id;
      const ps = arm.alloc.filter(
        (e) => e.name === "RebalanceProcessed" && same(e.args.vault as string, arm.vault) && e.args.requestId === id,
      );
      const p = ps[0];
      if (p) {
        const x = p.args as { status: number; moved: bigint; reason: Hex };
        loop.callback = {
          ...leg(w, "callback", BASE, p.tx, p.block, [
            `rebalance -> RebalanceProcessed(${id}, ${STATUS[x.status] ?? x.status})`,
          ]),
          logIndex: p.logIndex,
          status: x.status,
          statusName: STATUS[x.status] ?? `status ${x.status}`,
          moved: x.moved.toString(),
          movedTokens: formatEther(x.moved),
          reason: x.reason,
        };
        const btx = w.baseTxs.get(key(p.tx));
        const got = btx ? decodeDelivered(btx.input) : undefined;
        checks.callbackDelivered = ps.length === 1 && !!req && !!got && sameCallback(req.cfg, got, arm.rr);
      } else {
        checks.callbackDelivered = false;
      }
      const ra = arm.rrEv.find((e) => e.name === "AckReceived" && e.args.requestId === id);
      const raR = ra ? w.lasna.get(key(ra.tx)) : undefined;
      if (ra)
        loop.rrAck = {
          ...leg(w, "ack", LASNA, ra.tx, ra.block, [`AckReceived(${id}, ${STATUS[Number(ra.args.status)]})`]),
          status: Number(ra.args.status),
        };
      const reacted = (x: Reaction | undefined) =>
        !!x &&
        !!p &&
        x.refAgrees &&
        x.status === 1 &&
        x.ref?.chainId === BASE &&
        same(x.ref.tx, p.tx) &&
        x.ref.logIndex === p.logIndex;
      checks.ackReacted = reacted(raR) && !!loop.callback && loop.rrAck?.status === loop.callback.status;
      if (arm.arm === "B") {
        const ob = w.fr.find((e) => e.name === "RebalanceObserved" && e.args.requestId === id);
        const obR = ob ? w.lasna.get(key(ob.tx)) : undefined;
        if (ob) {
          loop.observed = {
            ...leg(w, "observed by FR-LAB", LASNA, ob.tx, ob.block, [`RebalanceObserved(${id})`]),
            status: Number(ob.args.status),
            moved: String(ob.args.moved),
          };
        }
        checks.observedByFrLab =
          reacted(obR) &&
          !!loop.callback &&
          loop.observed?.status === loop.callback.status &&
          loop.observed?.moved === loop.callback.moved;
      }
      // Causality on each chain's own ledger (a Cron origin is on Lasna, a vault flow on Base).
      const onBase = loop.origin?.chainId === BASE;
      checks.blockOrder =
        nondecreasing([...(onBase ? [] : [loop.origin?.block]), loop.request?.block, loop.rrAck?.block]) &&
        (!loop.observed || nondecreasing([loop.request?.block, loop.observed.block])) &&
        (!onBase || nondecreasing([loop.origin?.block, loop.callback?.block]));
      const t = [loop.origin?.ts, loop.request?.ts, loop.callback?.ts, loop.rrAck?.ts];
      loop.latency = {
        base: onBase
          ? {
              originToCallbackSec: diff(t[0], t[2]),
              originToCallbackBlocks: diff(loop.origin?.block, loop.callback?.block),
            }
          : {},
        lasna: {
          requestToAckSec: diff(t[1], t[3]),
          requestToAckBlocks: diff(loop.request?.block, loop.rrAck?.block),
          ...(onBase
            ? {}
            : { originToAckSec: diff(t[0], t[3]), originToAckBlocks: diff(loop.origin?.block, loop.rrAck?.block) }),
        },
        crossChain: {
          pingToAckSec: diff(t[0], t[3]),
          originToRequestSec: diff(t[0], t[1]),
          requestToCallbackSec: diff(t[1], t[2]),
          callbackToAckSec: diff(t[2], t[3]),
        },
      };
      loop.verified = Object.values(checks).every(Boolean);
      out.push(loop);
    }
  }
  return out;
}

/* -------------------------------------------------------------------------------------------- skips and the gate */

export interface VaultInfo {
  minGapBlocks: bigint;
  ackTimeoutBlocks: bigint;
  heartbeatBlocks: bigint;
  maxAttempts: number;
  dirty: boolean;
  attempts: number;
  failures: number;
  inFlight: bigint;
  sentAt: bigint;
  lastHeartbeat: bigint;
}

export function decodeVaultInfo(ret: Hex): VaultInfo {
  const [p, s] = decodeAbiParameters(RR_VIEW[0].outputs, ret);
  return {
    minGapBlocks: p.minGapBlocks,
    ackTimeoutBlocks: p.ackTimeoutBlocks,
    heartbeatBlocks: p.heartbeatBlocks,
    maxAttempts: p.maxAttempts,
    dirty: s.dirty,
    attempts: s.attempts,
    failures: s.failures,
    inFlight: s.inFlight,
    sentAt: s.sentAt,
    lastHeartbeat: s.lastHeartbeat,
  };
}

export interface PokeSkip {
  epoch: number;
  reason: number;
  reasonName: string;
  tx: Hex;
  block: number;
  utc?: string;
  url: string;
  /** RR-B's vaultInfo(84532, vault B) at the block before the skip. */
  rrB?: {
    readAtBlock: number;
    minGapBlocks: number;
    failures: number;
    attempts: number;
    inFlight: string;
    dirty: boolean;
    sentAt: number;
    gapEndBlock: number;
    blocksSinceRun: number;
    blocksShort: number;
  };
  /** RR-B's request sent at `sentAt` (its last run). */
  lastRun?: { requestId: string; tx: Hex; block: number; url: string; trigger: string; status?: string };
  /** FR's own test, replayed on RR-B's state: idle, no failures, and block < sentAt + (minGap << failures). */
  minGapHolds: boolean;
}

export function buildSkips(w: World, infoBefore: Map<number, VaultInfo>, rebalance: RebalanceLoop[]): PokeSkip[] {
  return w.fr
    .filter((e) => e.name === "RRPokeSkipped")
    .map((e) => {
      const reason = Number(e.args.reason);
      const s: PokeSkip = {
        epoch: Number(e.args.epoch),
        reason,
        reasonName: SKIP_REASON[reason] ?? `reason ${reason}`,
        tx: e.tx,
        block: e.block,
        utc: utc(w.lasnaTs.get(e.block)),
        url: txUrl(LASNA, e.tx),
        minGapHolds: false,
      };
      const v = infoBefore.get(e.block);
      if (v) {
        const gapEnd = v.sentAt + (v.minGapBlocks << BigInt(v.failures));
        s.rrB = {
          readAtBlock: e.block - 1,
          minGapBlocks: Number(v.minGapBlocks),
          failures: v.failures,
          attempts: v.attempts,
          inFlight: v.inFlight.toString(),
          dirty: v.dirty,
          sentAt: Number(v.sentAt),
          gapEndBlock: Number(gapEnd),
          blocksSinceRun: e.block - Number(v.sentAt),
          blocksShort: Number(gapEnd) - e.block,
        };
        s.minGapHolds =
          v.inFlight === 0n && v.failures === 0 && v.attempts === 0 && v.sentAt !== 0n && BigInt(e.block) < gapEnd;
        const run = w.rrB.find((x) => x.name === "RebalanceRequested" && x.block === Number(v.sentAt));
        if (run) {
          const id = (run.args.requestId as bigint).toString();
          const l = rebalance.find((r) => r.arm === "B" && r.requestId === id);
          s.lastRun = {
            requestId: id,
            tx: run.tx,
            block: run.block,
            url: txUrl(LASNA, run.tx),
            trigger: l?.trigger ?? "unknown",
            status: l?.callback?.statusName,
          };
        }
      }
      return s;
    });
}

/** TierChanged's ratio, coverage and eMin are WAD (ForesightScore: Q24 * 1e18 >> 24); eMin is ln E in nats. */
export interface GateChange {
  from: string;
  to: string;
  reason: string;
  ratio: number;
  coverage: number;
  eMinLnE: number;
  wad: { ratio: string; coverage: string; eMin: string };
  tick?: number;
  tx: Hex;
  block: number;
  utc?: string;
  url: string;
  /** The publish the change triggered (P_TIER), in the same reaction. */
  publishEpoch?: number;
}

export function buildGate(w: World): GateChange[] {
  return w.fr
    .filter((e) => e.name === "TierChanged")
    .map((e) => {
      const a = e.args as { from: number; to: number; reason: number; ratio: bigint; coverage: bigint; eMin: bigint };
      const pub = w.fr.find((x) => same(x.tx, e.tx) && x.name === "PublishRequested");
      const tick = w.fr.find((x) => same(x.tx, e.tx) && x.name === "Scored")?.args.tick;
      return {
        from: TIER[a.from] ?? String(a.from),
        to: TIER[a.to] ?? String(a.to),
        reason: TIER_REASON[a.reason] ?? String(a.reason),
        ratio: Number(a.ratio) / 1e18,
        coverage: Number(a.coverage) / 1e18,
        eMinLnE: Number(a.eMin) / 1e18,
        wad: { ratio: a.ratio.toString(), coverage: a.coverage.toString(), eMin: a.eMin.toString() },
        tick: tick !== undefined ? Number(tick) : undefined,
        tx: e.tx,
        block: e.block,
        utc: utc(w.lasnaTs.get(e.block)),
        url: txUrl(LASNA, e.tx),
        publishEpoch: pub ? Number(pub.args.epoch) : undefined,
      };
    });
}

/* -------------------------------------------------------------------------------------------------------- showcase */

export interface Showcase {
  label: string;
  kind: "publish" | "rebalance";
  legs: Leg[];
  latency: Latency;
}

/**
 * Up to `max` fully verified loops for the README, chosen in this order and listed by time: the gate-open publish (the
 * TierChanged reaction's publish, and what its ack did about RR-B), the first publish, the first material publish with
 * the gate open (a DELTA trigger), then vault B's Executed rebalances (team RR-B; FR-LAB observes each).
 */
export function pickShowcase(pub: PublishLoop[], reb: RebalanceLoop[], gate: GateChange[], max = 5): Showcase[] {
  const ok = pub.filter((l) => l.verified);
  const picked: Showcase[] = [];
  const seen = new Set<string>();
  const tags = (l: PublishLoop) =>
    `${l.triggers.join("+")}, ${l.flagNames.filter((f) => !f.startsWith("KIND_")).join(" ") || "gate closed"}`;
  const poke = (l: PublishLoop) =>
    l.poke ? `; ack: ${l.poke.event}${l.poke.reasonName ? ` ${l.poke.reasonName}` : ""}` : "";
  const addPub = (l: PublishLoop | undefined, label: string) => {
    if (!l || seen.has(`p${l.epoch}`) || picked.length >= max) return;
    seen.add(`p${l.epoch}`);
    picked.push({ label, kind: "publish", legs: [l.origin!, ...l.hops, l.callback!, l.ack!], latency: l.latency });
  };
  for (const g of gate) {
    const l = ok.find((x) => x.epoch === g.publishEpoch);
    if (l)
      addPub(
        l,
        `gate-open publish: TierChanged ${g.from} -> ${g.to} at tick ${l.tick}, epoch ${l.epoch} (${tags(l)})${poke(l)}`,
      );
  }
  addPub(ok[0], `first publish: tick ${ok[0]?.tick}, epoch ${ok[0]?.epoch} (${ok[0] && tags(ok[0])})`);
  const delta = ok.find((l) => l.triggers.includes("DELTA") && l.flagNames.includes("GATE_OPEN"));
  addPub(
    delta,
    `material publish: tick ${delta?.tick}, epoch ${delta?.epoch} (${delta && tags(delta)})${delta ? poke(delta) : ""}`,
  );
  for (const r of reb.filter((x) => x.verified && x.arm === "B" && x.callback?.statusName === "Executed")) {
    if (picked.length >= max) break;
    picked.push({
      label: `vault B rebalance: RR-B request ${r.requestId} (${r.trigger}), allocator B Executed, moved ${r.callback!.movedTokens} tWETH; FR-LAB observed it`,
      kind: "rebalance",
      legs: [r.origin!, r.request!, r.callback!, r.rrAck!, ...(r.observed ? [r.observed] : [])],
      latency: r.latency,
    });
  }
  return picked.sort((a, b) => (a.legs[0].ts ?? 0) - (b.legs[0].ts ?? 0) || a.legs[0].block - b.legs[0].block);
}

/* ----------------------------------------------------------------------------------------------------------- trace */

/**
 * FR-LAB's trace hash, as reports/tmp/mini-trace/trace.mts and `make mini` chain it: h = keccak256(abi.encode(h,
 * topics, data)) over the events in log order, ConfigLocked left out, AckReceived's data reduced to its status (its
 * landedAtMs and latencyBlocks are timing). Returns the hash and the per-event hashed form.
 */
export function traceHash(evs: Ev[]): { hash: Hex; lines: { topics: Hex[]; data: Hex }[] } {
  let h = word(0);
  const lines: { topics: Hex[]; data: Hex }[] = [];
  for (const e of evs) {
    if (e.name === "ConfigLocked") continue;
    let data = e.data;
    if (e.name === "AckReceived")
      data = encodeAbiParameters([{ type: "uint8" }], [Number(BigInt(e.data.slice(0, 66)) & 0xffn)]);
    h = keccak256(
      encodeAbiParameters([{ type: "bytes32" }, { type: "bytes32[]" }, { type: "bytes" }], [h, e.topics, data]),
    );
    lines.push({ topics: e.topics, data });
  }
  return { hash: h, lines };
}

/** The first index where two hashed traces differ (topics or data), or -1 when one is a prefix of the other. */
export function firstDifference(a: { topics: Hex[]; data: Hex }[], b: { topics: Hex[]; data: Hex }[]): number {
  const n = Math.min(a.length, b.length);
  for (let i = 0; i < n; i++) {
    if (
      a[i].data.toLowerCase() !== b[i].data.toLowerCase() ||
      a[i].topics.join().toLowerCase() !== b[i].topics.join().toLowerCase()
    )
      return i;
  }
  return a.length === b.length ? -1 : n;
}

/* ------------------------------------------------------------------------------------------------------------ cost */

export interface Sample {
  block: number;
  balance: bigint;
  debt: bigint;
}

/** Spent and topped up between samples, from balance minus debt (paying debt moves both, so it nets out). */
export function spend(samples: Sample[]): { spent: bigint; topUps: bigint } {
  let spent = 0n;
  let topUps = 0n;
  for (let i = 1; i < samples.length; i++) {
    const d = samples[i - 1].balance - samples[i - 1].debt - (samples[i].balance - samples[i].debt);
    if (d > 0n) spent += d;
    else topUps -= d;
  }
  return { spent, topUps };
}

/** Sample blocks: `from`, every `step` after it, each of `extra`, and `to`; sorted, unique. */
export function sampleBlocks(from: bigint, to: bigint, step: bigint, extra: bigint[] = []): bigint[] {
  const s = new Set<bigint>([from, to, ...extra.filter((b) => b >= from && b <= to)]);
  for (let b = from + step; b < to; b += step) s.add(b);
  return [...s].sort((a, b) => (a < b ? -1 : a > b ? 1 : 0));
}

/* --------------------------------------------------------------------------------------------------------- collect */

export interface CollectOpts {
  lasna: Reader;
  base: Reader;
  dep: Dep;
  frAbi: Abi;
  lockBlock: bigint;
  lasnaTo?: bigint;
  baseFrom?: bigint;
  baseTo?: bigint;
  /** reports/mini/tape.json's tapeId, tapeHash and scheduleHash; mini.json's probeScheduleHash. */
  committed: { tapeId?: Hex; tapeHash: Hex; scheduleHash: Hex; probeScheduleHash?: Hex };
  /** The Foundry rehearsal (reports/mini): its trace hash, event counts and hashed lines. */
  foundry?: { traceHash: Hex; events: Record<string, number>; lines: { tick?: number; topics: Hex[]; data: Hex }[] };
  /** Foundry's lREACT estimate per contract (reports/mini/mini.json), shown next to the measurement. */
  foundryLReact?: Record<string, number>;
  sampleStep?: bigint;
  /** Read every driver tx's receipt to sum its fees (default true). */
  fees?: boolean;
  log?: (s: string) => void;
}

export async function collect(o: CollectOpts) {
  const { lasna, base, dep } = o;
  const say = o.log ?? (() => {});
  const lasnaTo = o.lasnaTo ?? (await lasna.head());

  // The lock: FR-LAB's ConfigLocked in `lockBlock`.
  const lockEv = decodeLogs(o.frAbi, await lasna.logs(dep.frLab, o.lockBlock, o.lockBlock)).find(
    (e) => e.name === "ConfigLocked",
  );
  if (!lockEv) throw new Error(`no ConfigLocked of FR-LAB ${dep.frLab} in Lasna block ${o.lockBlock}`);
  const lockTs = await lasna.ts(o.lockBlock);
  const baseTo = o.baseTo ?? (await base.head());
  const baseFrom = o.baseFrom ?? (await blockAtTime(base, lockTs, baseTo));
  const from = o.lockBlock + 1n;
  say(`Lasna ${from}..${lasnaTo}, Base Sepolia ${baseFrom}..${baseTo}: reading logs`);

  const [frLogs, rrALogs, rrBLogs, driverLogs, storeLogs, allocALogs, allocBLogs, probeLogs] = await Promise.all([
    lasna.logs(dep.frLab, from, lasnaTo),
    lasna.logs(dep.rrA, from, lasnaTo),
    lasna.logs(dep.rrB, from, lasnaTo),
    base.logs(dep.driver, baseFrom, baseTo),
    base.logs(dep.store, baseFrom, baseTo),
    base.logs(dep.allocA, baseFrom, baseTo),
    base.logs(dep.allocB, baseFrom, baseTo),
    base.logs(dep.probe, baseFrom, baseTo),
  ]);
  const fr = decodeLogs(o.frAbi, frLogs);
  const rrA = decodeLogs(RR_EVENTS, rrALogs);
  const rrB = decodeLogs(RR_EVENTS, rrBLogs);
  const driver = decodeLogs(DRIVER_EVENTS, driverLogs);
  const store = decodeLogs(STORE_EVENTS, storeLogs);
  const allocA = decodeLogs(ALLOC_EVENTS, allocALogs);
  const allocB = decodeLogs(ALLOC_EVENTS, allocBLogs);
  const probe = decodeLogs(PROBE_EVENTS, probeLogs);

  // Every Lasna reaction behind an FR-LAB or RR event: receipt (ref fields, CallbackRequest logs) and input (LogRecord).
  const lasnaHashes = [
    ...new Map([...frLogs, ...rrALogs, ...rrBLogs].map((l) => [key(l.transactionHash), l.transactionHash])).values(),
  ];
  say(
    `${fr.length} FR-LAB events, ${rrA.length + rrB.length} RR events in ${lasnaHashes.length} Lasna txs: reading receipts`,
  );
  // Filled in chain order (block, then the reaction's first log), not in the order the RPC answers, so two reactions
  // in one Lasna block keep their on-chain order and a rerun writes the same record.
  const firstLog = new Map<string, number>();
  for (const l of [...frLogs, ...rrALogs, ...rrBLogs]) {
    const k = key(l.transactionHash);
    const at = num(l.blockNumber) * 1e6 + num(l.logIndex);
    if (!firstLog.has(k) || at < firstLog.get(k)!) firstLog.set(k, at);
  }
  lasnaHashes.sort((a, b) => firstLog.get(key(a))! - firstLog.get(key(b))!);
  const lasnaMap = new Map<string, Reaction>(
    await Promise.all(
      lasnaHashes.map(async (h) => {
        const [rc, tx] = await Promise.all([lasna.receipt(h), lasna.tx(h)]);
        return [key(h), reactionOf(rc, tx)] as const;
      }),
    ),
  );
  const lasnaTs = new Map<number, number>();
  const lasnaBlocks = new Set<number>([Number(o.lockBlock), ...[...lasnaMap.values()].map((r) => r.block)]);
  // Cron origins of RR requests live on Lasna too.
  for (const r of lasnaMap.values()) if (r.record?.chainId === LASNA) lasnaBlocks.add(r.record.blockNumber);
  await Promise.all([...lasnaBlocks].map(async (b) => lasnaTs.set(b, await lasna.ts(b))));
  for (const r of lasnaMap.values()) r.ts = lasnaTs.get(r.block);

  // Base: the receipt of every log a reaction names there, and every callback tx's receipt and input.
  const callbackTxs = [...store.filter((e) => e.name === "ForecastAck"), ...allocA, ...allocB].map((e) => e.tx);
  const refTxs = [...lasnaMap.values()].filter((r) => r.record?.chainId === BASE).map((r) => r.record!.txHash);
  const baseHashes = [...new Map([...callbackTxs, ...refTxs].map((h) => [key(h), h])).values()];
  say(`${baseHashes.length} Base Sepolia txs named by reactions or callbacks: reading receipts`);
  const baseReceipts = new Map<string, RawReceipt>();
  const baseTxs = new Map<string, RawTx>();
  await Promise.all([
    ...baseHashes.map(async (h) => baseReceipts.set(key(h), await base.receipt(h))),
    ...callbackTxs.map(async (h) => baseTxs.set(key(h), await base.tx(h))),
  ]);
  const baseTs = new Map<number, number>();
  const baseBlocks = new Set<number>([
    ...[...baseReceipts.values()].map((r) => num(r.blockNumber)),
    ...driver
      .filter((e) => ["TapeOpened", "TapeClosed", "TapeAttested", "ExpectedScheduleSet"].includes(e.name))
      .map((e) => e.block),
    ...probe.filter((e) => e.name === "ScheduleSealed").map((e) => e.block),
  ]);
  await Promise.all([...baseBlocks].map(async (b) => baseTs.set(b, await base.ts(b))));

  const w: World = {
    dep,
    fr,
    rrA,
    rrB,
    driver,
    store,
    allocA,
    allocB,
    lasna: lasnaMap,
    baseReceipts,
    baseTxs,
    lasnaTs,
    baseTs,
  };
  const publish = buildPublishLoops(w);
  const rebalance = buildRebalanceLoops(w);
  const gate = buildGate(w);

  // RR-B's state at the block before each RRPokeSkipped.
  const infoBefore = new Map<number, VaultInfo>();
  const vaultInfoCall = encodeFunctionData({
    abi: RR_VIEW,
    functionName: "vaultInfo",
    args: [BigInt(BASE), dep.vaultB],
  });
  await Promise.all(
    fr
      .filter((e) => e.name === "RRPokeSkipped")
      .map(async (e) => {
        infoBefore.set(e.block, decodeVaultInfo(await lasna.call(dep.rrB, vaultInfoCall, BigInt(e.block - 1))));
      }),
  );
  const skips = buildSkips(w, infoBefore, rebalance);

  // The PreRegistry's entries (at the end of the range).
  const count = Number(
    BigInt(await lasna.call(dep.registry, encodeFunctionData({ abi: REGISTRY_VIEW, functionName: "count" }), lasnaTo)),
  );
  const entries = await Promise.all(
    Array.from({ length: count }, async (_, i) => {
      const ret = await lasna.call(
        dep.registry,
        encodeFunctionData({ abi: REGISTRY_VIEW, functionName: "entry", args: [BigInt(i)] }),
        lasnaTo,
      );
      const [e] = decodeAbiParameters(REGISTRY_VIEW[1].outputs, ret);
      return { index: i, kind: e.kind, hash: e.hash, blockNumber: Number(e.blockNumber) };
    }),
  );

  const tape = await tapeSummary(o, w, probe, entries, baseFrom);
  const cost = await costSummary(o, w, tape, lasnaTo);
  const trace = traceSummary(o, fr);
  const showcase = pickShowcase(publish, rebalance, gate);

  return {
    lock: {
      block: Number(o.lockBlock),
      utc: utc(lockTs),
      tx: lockEv.tx,
      url: txUrl(LASNA, lockEv.tx),
      ...(plain(lockEv.args) as object),
    },
    ranges: {
      lasna: { from: Number(from), to: Number(lasnaTo) },
      base: { from: Number(baseFrom), to: Number(baseTo) },
    },
    fr,
    rrEvents: { A: rrA, B: rrB },
    lasnaMap,
    publish,
    rebalance,
    gate,
    skips,
    tape,
    cost,
    trace,
    showcase,
    rpcCalls: { lasna: lasna.calls, base: base.calls },
  };
}

async function tapeSummary(
  o: CollectOpts,
  w: World,
  probe: Ev[],
  entries: { index: number; kind: Hex; hash: Hex; blockNumber: number }[],
  baseFrom: bigint,
) {
  const d = w.driver;
  const opened = [...d]
    .reverse()
    .find((e) => e.name === "TapeOpened" && (!o.committed.tapeId || same(e.args.tapeId as string, o.committed.tapeId)));
  const tapeId = opened?.args.tapeId as Hex | undefined;
  const ofTape = (e: Ev) => !tapeId || !("tapeId" in e.args) || same(e.args.tapeId as string, tapeId);
  const closed = d.find((e) => e.name === "TapeClosed" && ofTape(e));
  const attested = d.find((e) => e.name === "TapeAttested" && ofTape(e));
  const expected = [...d]
    .reverse()
    .find((e) => e.name === "ExpectedScheduleSet" && (!opened || e.block <= opened.block));
  // The run: from setExpectedSchedule (tape/driver.ts sends it right before openTape) to closeTape.
  const start = expected ?? opened;
  const inRun = d.filter((e) => start && e.block >= start.block && (!closed || e.block <= closed.block));
  // A log that is not a driver event is a frame's mainnet log re-emitted by the driver (TapeFrame.nReemitted).
  const label = (e: Ev) => (e.name !== "unknown" ? e.name : `re-emitted ${TOPIC_NAMES[e.topics[0]] ?? e.topics[0]}`);
  const counts: Record<string, number> = {};
  for (const e of inRun) counts[label(e)] = (counts[label(e)] ?? 0) + 1;
  const frames = inRun.filter((e) => e.name === "TapeFrame");
  const reemitted = {
    logs: inRun.filter((e) => e.name === "unknown").length,
    sumOfFrameNReemitted: frames.reduce((n, e) => n + Number(e.args.nReemitted), 0),
    sumOfFrameNLogs: frames.reduce((n, e) => n + Number(e.args.nLogs), 0),
  };
  const ticks = inRun.filter((e) => e.name === "TapeTick" && ofTape(e)).map((e) => Number(e.args.tickNo));
  const runTxs = [...new Map(inRun.map((e) => [key(e.tx), e])).values()];
  const at = (e?: Ev) =>
    e ? { tx: e.tx, block: e.block, utc: utc(w.baseTs.get(e.block)), url: txUrl(BASE, e.tx) } : undefined;
  const reg = (h?: Hex) => entries.find((x) => h && same(x.hash, h));
  const tapeHash = opened?.args.tapeHash as Hex | undefined;
  const scheduleHash = attested?.args.scheduleHash as Hex | undefined;
  const probeCounts: Record<string, number> = {};
  for (const e of probe) probeCounts[e.name] = (probeCounts[e.name] ?? 0) + 1;
  const attempts = probe.filter((e) => e.name === "WithdrawAttempt");
  const byArm: Record<string, { attempts: number; okFirstTry: number; refused: number; servedLater: number }> = {};
  for (const e of attempts) {
    const a = (byArm[String(e.args.arm)] ??= { attempts: 0, okFirstTry: 0, refused: 0, servedLater: 0 });
    a.attempts++;
    if (e.args.ok) a.okFirstTry++;
    else a.refused++;
  }
  for (const e of probe.filter((x) => x.name === "WithdrawServed")) {
    (byArm[String(e.args.arm)] ??= { attempts: 0, okFirstTry: 0, refused: 0, servedLater: 0 }).servedLater++;
  }
  const sealed = probe.find((e) => e.name === "ScheduleSealed");
  // The driver's sender: the account that sent openTape.
  const sender = opened ? (await o.base.tx(opened.tx)).from : undefined;
  return {
    driver: w.dep.driver,
    tapeId,
    sender,
    searchedFromBlock: Number(baseFrom),
    opened: opened && {
      ...at(opened),
      fromBlock: Number(opened.args.fromBlock),
      toBlock: Number(opened.args.toBlock),
      fromTime: Number(opened.args.fromTime),
      tickSeconds: Number(opened.args.tickSeconds),
      tapeHash,
      flags: Number(opened.args.flags),
      label: opened.args.label as string,
      snapshotWords: (opened.args.snapshot as unknown[]).length,
    },
    expectedSchedule: expected && { ...at(expected), scheduleHash: expected.args.scheduleHash as Hex },
    closed: closed && {
      ...at(closed),
      runningHash: closed.args.runningHash as Hex,
      hashMatches: closed.args.hashMatches as boolean,
      frames: Number(closed.args.frames),
      logs: Number(closed.args.logs),
      ticks: Number(closed.args.ticks),
    },
    attested: attested && { ...at(attested), scheduleHash, scheduleMatches: attested.args.scheduleMatches as boolean },
    committed: {
      tapeHash: o.committed.tapeHash,
      tapeHashMatches: same(tapeHash, o.committed.tapeHash),
      tapeHashInPreRegistry: reg(o.committed.tapeHash)?.index ?? null,
      scheduleHash: o.committed.scheduleHash,
      scheduleHashMatches: same(scheduleHash, o.committed.scheduleHash),
      scheduleHashInPreRegistry: reg(o.committed.scheduleHash)?.index ?? null,
      probeScheduleHash: o.committed.probeScheduleHash,
      probeScheduleHashInPreRegistry: reg(o.committed.probeScheduleHash)?.index ?? null,
      preRegistryEntries: entries.length,
    },
    ticks: { count: ticks.length, first: ticks[0], last: ticks.at(-1) },
    itemsApplied: (counts.TapeTick ?? 0) + (counts.TapeFrame ?? 0),
    counts,
    reemitted,
    driverTxs: runTxs.length,
    firstTx: at(runTxs[0]),
    lastTx: at(runTxs.at(-1)),
    probe: {
      address: w.dep.probe,
      events: probeCounts,
      withdrawAttemptsByArm: byArm,
      scheduleSealed: sealed && {
        ...at(sealed),
        hash: sealed.args.hash as Hex,
        count: Number(sealed.args.count),
        matchesCommitted: same(sealed.args.hash as string, o.committed.probeScheduleHash),
      },
    },
  };
}

async function costSummary(o: CollectOpts, w: World, tape: Awaited<ReturnType<typeof tapeSummary>>, lasnaTo: bigint) {
  const { lasna, base, dep } = o;
  const lock = o.lockBlock;
  const end = BigInt(w.fr.at(-1)?.block ?? Number(lasnaTo));
  const blocks = sampleBlocks(lock, lasnaTo, o.sampleStep ?? 1000n, [end]);
  const debtCall = (a: Address) => encodeFunctionData({ abi: SYSTEM_ABI, functionName: "debt", args: [a] });
  const contracts: [string, Address][] = [
    ["frLab", dep.frLab],
    ["rrA", dep.rrA],
    ["rrB", dep.rrB],
  ];
  const lreact: Record<string, unknown> = {};
  for (const [name, addr] of contracts) {
    const samples: Sample[] = await Promise.all(
      blocks.map(async (b) => ({
        block: Number(b),
        balance: await lasna.balance(addr, b),
        debt: BigInt(await lasna.call(SYSTEM, debtCall(addr), b)),
      })),
    );
    const upTo = (b: bigint) => spend(samples.filter((s) => s.block <= Number(b)));
    const s0 = samples[0];
    const sEnd = samples.find((s) => s.block === Number(end))!;
    const sHead = samples.at(-1)!;
    lreact[name] = {
      address: addr,
      atLock: { block: s0.block, balance: formatEther(s0.balance), debt: formatEther(s0.debt) },
      atRunEnd: { block: sEnd.block, balance: formatEther(sEnd.balance), debt: formatEther(sEnd.debt) },
      atHead: { block: sHead.block, balance: formatEther(sHead.balance), debt: formatEther(sHead.debt) },
      spentLockToRunEnd: formatEther(upTo(end).spent),
      spentLockToHead: formatEther(upTo(lasnaTo).spent),
      topUpsSeen: formatEther(upTo(lasnaTo).topUps),
      samples: samples.length,
      foundryEstimate: o.foundryLReact?.[name],
    };
  }
  const frTxs = [...w.lasna.values()].filter((r) => same(r.target, dep.frLab));
  const frFees = frTxs.reduce((s, r) => s + r.feeWei, 0n);
  const frGas = frTxs.reduce((s, r) => s + r.gasUsed, 0n);

  // Base Sepolia: the deployer (the driver's sender) over the driver's transactions of the run.
  let baseCost: Record<string, unknown> | undefined;
  if (tape.sender && tape.firstTx && tape.lastTx) {
    const b0 = BigInt(tape.firstTx.block) - 1n;
    const b1 = BigInt(tape.lastTx.block);
    const [bal0, bal1, n0, n1] = await Promise.all([
      base.balance(tape.sender, b0),
      base.balance(tape.sender, b1),
      base.nonce(tape.sender, b0),
      base.nonce(tape.sender, b1),
    ]);
    baseCost = {
      deployer: tape.sender,
      fromBlock: Number(b0),
      toBlock: Number(b1),
      balanceBefore: formatEther(bal0),
      balanceAfter: formatEther(bal1),
      spentEth: formatEther(bal0 - bal1),
      txsSent: n1 - n0,
      driverTxs: tape.driverTxs,
    };
    if (o.fees !== false) {
      const hashes = [
        ...new Map(
          w.driver.filter((e) => e.block > Number(b0) && e.block <= Number(b1)).map((e) => [key(e.tx), e.tx]),
        ).values(),
      ];
      const rcs = await Promise.all(hashes.map((h) => base.receipt(h)));
      const fees = rcs
        .filter((r) => same(r.from, tape.sender))
        .reduce((s, r) => s + big(r.gasUsed) * big(r.effectiveGasPrice) + big(r.l1Fee), 0n);
      baseCost.driverTxFeesEth = formatEther(fees);
      baseCost.feesEqualBalanceDrop = fees === bal0 - bal1;
    }
  }
  return {
    lreact,
    frLabReactionTxs: {
      txs: frTxs.length,
      gasUsed: frGas.toString(),
      feesLReact: formatEther(frFees),
      note: "receipts of the Lasna reaction txs that emitted an FR-LAB event (gasUsed x effectiveGasPrice); reactions that logged nothing (Morpho and Aave mirror updates, no-op repeats) are not in this sum, so the balance drop is the measurement",
    },
    base: baseCost,
  };
}

function traceSummary(o: CollectOpts, fr: Ev[]) {
  const t = traceHash(fr);
  const counts: Record<string, number> = {};
  for (const e of fr) if (e.name !== "ConfigLocked") counts[e.name] = (counts[e.name] ?? 0) + 1;
  const out: Record<string, unknown> = { events: t.lines.length, traceHash: t.hash, counts };
  if (o.foundry) {
    const i = firstDifference(t.lines, o.foundry.lines);
    const onchain = fr.filter((e) => e.name !== "ConfigLocked");
    const name = (topics?: Hex[]) => (topics ? (TOPIC_NAMES[topics[0]] ?? topics[0]) : undefined);
    out.foundry = {
      traceHash: o.foundry.traceHash,
      events: o.foundry.lines.length,
      counts: o.foundry.events,
      equal: same(t.hash, o.foundry.traceHash),
      firstDifference:
        i < 0
          ? null
          : {
              index: i,
              onchain: onchain[i] && {
                event: onchain[i].name,
                block: onchain[i].block,
                tx: onchain[i].tx,
                data: t.lines[i].data,
              },
              foundry: o.foundry.lines[i] && {
                event: name(o.foundry.lines[i].topics),
                tick: o.foundry.lines[i].tick,
                data: o.foundry.lines[i].data,
              },
            },
    };
  }
  return { ...out, hashedLines: t.lines };
}

/* ------------------------------------------------------------------------------------------------------- render */

export type Collected = Awaited<ReturnType<typeof collect>>;

/** Decoded args for the record; packed words (Committed, EnsembleStep, Scored.committed) as 32-byte hex. */
export function argsView(e: Ev): Record<string, unknown> {
  if (e.name === "Committed" || e.name === "EnsembleStep") {
    const k = e.name === "Committed" ? "committed" : "hx";
    return { ...e.args, [k]: (e.args[k] as bigint[]).map((x) => word(x)) };
  }
  if (e.name === "Scored") return { ...e.args, committed: word(e.args.committed as bigint) };
  return e.args;
}

/** The JSON record: a pretty head, then reactions and events one per line. */
export function render(c: Collected, meta: Record<string, unknown>): { json: string; traceJsonl: string } {
  const { hashedLines, ...trace } = c.trace as { hashedLines: { topics: Hex[]; data: Hex }[] } & Record<
    string,
    unknown
  >;
  const reactions = [...c.lasnaMap.values()]
    .sort((a, b) => a.block - b.block)
    .map((r) => ({
      tx: r.tx,
      block: r.block,
      utc: utc(r.ts),
      url: txUrl(LASNA, r.tx),
      contract: r.target,
      gasUsed: r.gasUsed,
      reactedTo: r.record && {
        chainId: r.record.chainId,
        tx: r.record.txHash,
        logIndex: r.record.logIndex,
        block: r.record.blockNumber,
        emitter: r.record.contract,
        event: TOPIC_NAMES[r.record.topics[0]] ?? r.record.topics[0],
        url: txUrl(r.record.chainId, r.record.txHash),
      },
      refAgrees: r.refAgrees,
      callbacks: r.callbacks.map((x) => ({
        chainId: Number(x.cfg.chainId),
        recipient: x.cfg.recipient,
        gasLimit: x.cfg.gasLimit,
        call: decodePayload(x.cfg.payload)?.fn ?? "unknown",
      })),
    }));
  const events = c.fr
    .filter((e) => e.name !== "ConfigLocked")
    .map((e, i) => ({
      i,
      event: e.name,
      block: e.block,
      utc: utc(c.lasnaMap.get(key(e.tx))?.ts),
      ts: c.lasnaMap.get(key(e.tx))?.ts,
      tx: e.tx,
      logIndex: e.logIndex,
      args: argsView(e),
    }));
  const head = {
    ...meta,
    lock: c.lock,
    ranges: c.ranges,
    showcase: c.showcase,
    summary: {
      publishLoops: c.publish.length,
      publishLoopsVerified: c.publish.filter((l) => l.verified).length,
      rebalanceLoops: c.rebalance.length,
      rebalanceLoopsVerified: c.rebalance.filter((l) => l.verified).length,
      pokeSkips: c.skips.length,
      tierChanges: c.gate.length,
      frLabEvents: events.length,
      lasnaReactionTxs: reactions.length,
      rpcCalls: c.rpcCalls,
    },
    trace,
    gate: c.gate,
    pokeSkips: c.skips,
    publishLoops: c.publish,
    rebalanceLoops: c.rebalance,
    rrEvents: {
      A: c.rrEvents.A.map((e) => ({ event: e.name, block: e.block, tx: e.tx, args: e.args })),
      B: c.rrEvents.B.map((e) => ({ event: e.name, block: e.block, tx: e.tx, args: e.args })),
    },
    tape: c.tape,
    cost: c.cost,
  };
  const pretty = JSON.stringify(plain(head), null, 2);
  const lines = (xs: unknown[]) => xs.map((x) => `    ${JSON.stringify(plain(x))}`).join(",\n");
  const json = `${pretty.slice(0, -2)},\n  "reactions": [\n${lines(reactions)}\n  ],\n  "events": [\n${lines(events)}\n  ]\n}\n`;
  const fr = c.fr.filter((e) => e.name !== "ConfigLocked");
  const traceJsonl = hashedLines
    .map((l, i) =>
      JSON.stringify({
        i,
        block: fr[i].block,
        logIndex: fr[i].logIndex,
        tx: fr[i].tx,
        event: fr[i].name,
        topics: l.topics,
        data: l.data,
      }),
    )
    .join("\n");
  return { json, traceJsonl: `${traceJsonl}\n` };
}

const short = (h?: string) => (h ? `${h.slice(0, 10)}…` : "—");

/** "ping -> ack 2 s (two clocks); Base 15 blocks, 3 s; Lasna 2 blocks, 2 s". */
export function timing(l: Latency): string {
  const b = Object.entries(l.base);
  const n = Object.entries(l.lasna);
  const pair = (xs: [string, number | undefined][], unit: string) => {
    const blocks = xs.find(([k]) => k.endsWith("Blocks"))?.[1];
    const sec = xs.find(([k]) => k.endsWith("Sec"))?.[1];
    return blocks === undefined ? "" : `; ${unit} ${blocks} block${blocks === 1 ? "" : "s"}, ${sec} s`;
  };
  return `ping -> ack ${l.crossChain.pingToAckSec ?? "?"} s (two clocks)${pair(b, "Base")}${pair(n, "Lasna")}`;
}

export function toMarkdown(c: Collected): string {
  const rows = c.publish.map((l) =>
    [
      l.epoch,
      l.tick ?? "—",
      l.triggers.join("+"),
      l.flagNames.filter((f) => !f.startsWith("KIND_")).join(" ") || "—",
      short(l.origin?.tx),
      l.hops.map((h) => short(h.tx)).join(" → "),
      short(l.callback?.tx),
      l.callback?.statusName ?? "—",
      short(l.ack?.tx),
      l.poke ? `${l.poke.event}${l.poke.reasonName ? ` ${l.poke.reasonName}` : ""}` : "—",
      timing(l.latency),
      l.verified
        ? "yes"
        : `no (${Object.entries(l.checks)
            .filter(([, v]) => !v)
            .map(([k]) => k)
            .join(", ")})`,
    ].join(" | "),
  );
  const reb = c.rebalance.map((r) =>
    [
      r.arm,
      r.requestId,
      r.trigger,
      short(r.origin?.tx),
      short(r.request?.tx),
      short(r.callback?.tx),
      r.callback ? `${r.callback.statusName} ${r.callback.movedTokens}` : "—",
      short(r.rrAck?.tx),
      short(r.observed?.tx),
      timing(r.latency),
      r.verified
        ? "yes"
        : `no (${Object.entries(r.checks)
            .filter(([, v]) => !v)
            .map(([k]) => k)
            .join(", ")})`,
    ].join(" | "),
  );
  const show = c.showcase
    .map(
      (s, i) =>
        `${i + 1}. ${s.label} [${timing(s.latency)}]\n` +
        s.legs.map((l) => `   - ${l.role} (${l.chain}, block ${l.block}, ${l.utc}): ${l.url}`).join("\n"),
    )
    .join("\n");
  return (
    `Publish loops (origin TapeTick on Base Sepolia -> FR-LAB hops on Lasna -> setForecast on Base Sepolia -> AckReceived on Lasna)\n\n` +
    `| epoch | tick | trigger | flags | origin | hops | callback | ack status | ack | poke | timing | verified |\n|---|---|---|---|---|---|---|---|---|---|---|---|\n` +
    rows.map((r) => `| ${r} |`).join("\n") +
    `\n\nRebalance loops (team RRs)\n\n| arm | request id | trigger | origin | request | callback | status, moved | RR ack | FR-LAB observed | timing | verified |\n|---|---|---|---|---|---|---|---|---|---|---|\n` +
    reb.map((r) => `| ${r} |`).join("\n") +
    `\n\nFull loops for the README (each verified):\n${show}\n`
  );
}

/* ------------------------------------------------------------------------------------------------------- O4 note */

/** The trace part of the record (`render`'s `trace`), as the note reads it. */
export type NoteTrace = {
  traceHash: Hex;
  events: number;
  foundry?: {
    traceHash: Hex;
    events: number;
    equal: boolean;
    firstDifference?: {
      index: number;
      onchain?: { event?: string; data?: Hex };
      foundry?: { event?: string; tick?: number; data?: Hex };
    } | null;
  };
};

/** One rung of reports/mini-replay/summary.json's ladder (P4, `make mini-replay`), as far as the note reads it. */
export type ReplayRung = {
  replay: string;
  fullTrace?: { equal: boolean; hash: string; events: { foundry: number; onchain: number } } | null;
  modelPath?: { equal: boolean; hash: string; firstDifference?: { tick: number; event: string } | null } | null;
};

/** The publish ttl is 8 x tickSecs (ForesightReactive), PublishRequested's second data word. */
export const TTL_PER_TICK_SEC = 8;

/** The i-th 32-byte word of ABI-encoded data, or undefined when the data is shorter. */
const dataWord = (data: Hex, i: number): number | undefined => {
  const w = data.slice(2 + 64 * i, 2 + 64 * (i + 1));
  return w.length === 64 ? Number(BigInt(`0x${w}`)) : undefined;
};

/**
 * The record's opening: O4's acceptance first (met or MISSED, from the trace), then why it missed. The first
 * difference is read from the record (tick 1's PublishRequested: its ttl is the second data word). The causes come
 * from P4's post-hoc clock replay (reports/mini-replay/summary.json, `make mini-replay`) and are given only when that
 * file is present and its rehearsal and on-chain hashes are this record's: the Lasna clock sets the publish ttl but
 * not the model path (the clock rung's model path is the rehearsal's); the model path first differs where the
 * rehearsal's rung says, through FR-LAB's cross bit; Foundry fed the chain's own records at the chain's clock
 * reproduces the on-chain trace. Each sentence that uses the replay says post hoc, and the replay changes no verdict.
 */
export function o4Note(tr: NoteTrace, replay?: { ladder?: ReplayRung[] } | null): string {
  const f = tr.foundry;
  if (!f) return "";
  const acceptance =
    "O4's acceptance (FR-LAB's trace hash on chain equal to the Foundry rehearsal's, AckReceived timing left out)";
  if (f.equal) return `${acceptance} is met: ${tr.traceHash}. `;
  let s =
    `Misses first: ${acceptance} is MISSED: ${tr.events} events and ${tr.traceHash} on chain, ` +
    `${f.events} and ${f.traceHash} in Foundry. `;
  const fd = f.firstDifference;
  const ttlOn = fd?.onchain?.data ? dataWord(fd.onchain.data, 1) : undefined;
  const ttlF = fd?.foundry?.data ? dataWord(fd.foundry.data, 1) : undefined;
  const pub = fd?.onchain?.event === "PublishRequested" && fd?.foundry?.event === "PublishRequested";
  if (fd && pub && ttlOn !== undefined && ttlF !== undefined) {
    const secs =
      ttlOn % TTL_PER_TICK_SEC === 0 && ttlF % TTL_PER_TICK_SEC === 0
        ? `: tickSecs ${ttlOn / TTL_PER_TICK_SEC} s on chain against ${ttlF / TTL_PER_TICK_SEC} s of tape time in Foundry`
        : "";
    s +=
      `The first difference (trace.foundry.firstDifference, event ${fd.index}) is tick ${fd.foundry?.tick ?? "?"}'s ` +
      `PublishRequested: its publish ttl (${TTL_PER_TICK_SEC} x tickSecs) is ${ttlOn} on chain against ${ttlF} in ` +
      `Foundry, because FR-LAB measures tickSecs from the Lasna clock (block.timestamp${secs}). `;
  } else if (fd) {
    s += `trace.foundry.firstDifference gives the first event that differs (event ${fd.index}). `;
  }
  const rung = (name: string) => replay?.ladder?.find((r) => r.replay === name || r.replay.startsWith(`${name} `));
  const reh = rung("rehearsal");
  const clock = rung("clock");
  const inputs = rung("inputs");
  const mfd = reh?.modelPath?.firstDifference;
  const same = (a?: string, b?: string) => !!a && !!b && a.toLowerCase() === b.toLowerCase();
  if (!(reh?.fullTrace && same(reh.fullTrace.hash, f.traceHash) && mfd)) return s;
  if (clock?.modelPath && same(clock.modelPath.hash, reh.modelPath?.hash)) {
    s +=
      "Post hoc (make mini-replay, reports/mini-replay/summary.json), the Lasna clock enters only the publish path " +
      "(ttl, heartbeat, wind-down): replayed at the chain's clock alone, the model path is still the rehearsal's. ";
  }
  s +=
    `Post hoc (same file), the model path first differs at tick ${mfd.tick} (${mfd.event}) through FR-LAB's cross ` +
    "bit: on chain, Morpho logs that followed another market's log from the same mainnet transaction reached FR-LAB " +
    "with cross = 1, while the rehearsal's test library delivers tx hash 0 and so never sets it. ";
  const ft = inputs?.fullTrace;
  if (ft?.equal && same(ft.hash, tr.traceHash) && ft.events.foundry === tr.events) {
    s +=
      "Post hoc, Foundry, fed the chain's own delivered records at the chain's clock, reproduces FR-LAB's " +
      `${tr.events} on-chain events byte for byte (trace hash ${tr.traceHash}); this reproduces an implementation ` +
      "and does not turn O4's MISSED into a pass. ";
  }
  return s;
}

/* ----------------------------------------------------------------------------------------------------------- main */

async function main() {
  const arg = (name: string, fallback?: string) => {
    const i = process.argv.indexOf(`--${name}`);
    return i >= 0 ? process.argv[i + 1] : fallback;
  };
  const flag = (name: string) => process.argv.includes(`--${name}`);
  const read = (p: string) => JSON.parse(readFileSync(p, "utf8"));
  const conc = Number(arg("concurrency", "6"));
  const transport = (url: string) => http(url, { timeout: 60_000, retryCount: 5, retryDelay: 400 });
  const lasna = new Reader(
    createPublicClient({ transport: transport(arg("lasna", "https://lasna-rpc.rnk.dev")!) }) as PublicClient,
    LASNA,
    BigInt(arg("lasna-range") ?? LOG_RANGE.lasna.toString()),
    conc,
  );
  const base = new Reader(
    createPublicClient({
      transport: transport(arg("base", "https://base-sepolia-rpc.publicnode.com")!),
    }) as PublicClient,
    BASE,
    BigInt(arg("base-range") ?? LOG_RANGE.base.toString()),
    conc,
  );
  const ml = read(arg("lasna-deploy", "reports/deployments/mini-lasna.json")!);
  const mb = read(arg("base-deploy", "reports/deployments/mini-base.json")!);
  const dep: Dep = {
    frLab: ml.frLab,
    rrA: ml.rrAC,
    rrB: ml.rrB,
    registry: ml.registry,
    driver: mb.driver,
    store: mb.store,
    allocA: mb.allocAC,
    allocB: mb.allocB,
    vaultA: mb.vaults[0],
    vaultB: mb.vaults[2],
    probe: mb.probe,
    tWETH: mb.tWETH,
  };
  const abiPath = arg("abi", "out/ForesightReactive.sol/ForesightReactive.json")!;
  const frAbi: Abi = existsSync(abiPath) ? read(abiPath).abi : FR_EVENTS;
  const tape = read(arg("tape", "reports/mini/tape.json")!);
  const mini = read(arg("mini", "reports/mini/mini.json")!);
  const fTracePath = arg("foundry-trace", "reports/mini/fr-lab-trace.jsonl")!;
  const fLines = existsSync(fTracePath)
    ? readFileSync(fTracePath, "utf8")
        .trim()
        .split("\n")
        .map((l) => JSON.parse(l) as { tick?: number; topics: Hex[]; data: Hex })
    : [];
  const c = await collect({
    lasna,
    base,
    dep,
    frAbi,
    lockBlock: BigInt(arg("lock", "9870744")!),
    lasnaTo: arg("lasna-to") ? BigInt(arg("lasna-to")!) : undefined,
    baseFrom: arg("base-from") ? BigInt(arg("base-from")!) : undefined,
    baseTo: arg("base-to") ? BigInt(arg("base-to")!) : undefined,
    committed: {
      tapeId: tape.tapeId,
      tapeHash: tape.tapeHash,
      scheduleHash: tape.scheduleHash,
      probeScheduleHash: mini.probeScheduleHash,
    },
    foundry: fLines.length ? { traceHash: mini.frLabTraceHash, events: mini.events, lines: fLines } : undefined,
    foundryLReact: { frLab: mini.lREACT?.frLab?.lREACT, rrA: mini.lREACT?.rrA?.lREACT, rrB: mini.lREACT?.rrB?.lREACT },
    fees: !flag("no-fees"),
    log: (s) => process.stderr.write(`${s}\n`),
  });
  // The miss's causes come from P4's post-hoc clock replay when its summary is present (o4Note).
  const replayPath = arg("replay-summary", "reports/mini-replay/summary.json")!;
  const o4 = o4Note(c.trace as unknown as NoteTrace, existsSync(replayPath) ? read(replayPath) : null);
  const meta = {
    label: "On-chain, Mini (DEMO)",
    note:
      o4 +
      "DEMO: FR-LAB is kind 2, so nothing here is a claim (spec-v1.2 5.5, 11). The tape is a REPLAY of Ethereum mainnet (KelpDAO ticks 250-370; blocks 24908279-24909081), driven on Base Sepolia at 1x: NOT live. " +
      "Read-only reconstruction by ops/mini_loops.ts from Lasna and Base Sepolia RPC: each leg is joined by the Reactive receipt's refTx / refEventIndex (cross-checked with the LogRecord in the reaction's input) and each callback by its payload, never by time. Latencies are block timestamps at 1 s resolution; legs that cross chains compare two chains' clocks.",
    abi: existsSync(abiPath) ? abiPath : "ops/mini_loops.ts FR_EVENTS (out/ not built)",
    chains: { lasna: LASNA, base: BASE },
    addresses: dep,
    explorers: TX_URL,
  };
  const { json, traceJsonl } = render(c, meta);
  const jsonPath = arg("json", "reports/mini-onchain.json")!;
  const tracePath = arg("trace", "reports/mini-onchain-trace.jsonl")!;
  writeFileSync(jsonPath, json);
  writeFileSync(tracePath, traceJsonl);
  process.stdout.write(toMarkdown(c));
  const t = c.trace as unknown as { traceHash: Hex; events: number; foundry?: { equal: boolean; traceHash: Hex } };
  process.stdout.write(
    `\nFR-LAB trace: ${t.events} events, ${t.traceHash}` +
      (t.foundry ? ` (Foundry ${t.foundry.traceHash}: ${t.foundry.equal ? "equal" : "MISSED"})` : "") +
      `\nWrote ${jsonPath} and ${tracePath}.\n`,
  );
  if (c.showcase.length === 0) process.exitCode = 1;
}

if (isMain(import.meta.url)) {
  main().catch((e) => {
    console.error(e);
    process.exit(2);
  });
}
