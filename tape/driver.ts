// Submits an encoded tape (tape/encode_frames.ts output) to a TapeDriver at tape time x speed. REPLAY tooling.
//
// It is resumable: everything it needs is on-chain (`nextSeq`, `nextTickNo`, `openedAt`, `clockOffset`), so a run
// that stops for any reason continues where the chain says it stopped. A batch that reverts changes nothing on-chain
// (the driver applies frames atomically and in order); the driver re-reads the state and retries.
//
// Schedule: item due (wall clock, seconds) = openedAt + clockOffset + (tapeTime - fromTime) / speed.
// With --speed 0 every item is due at once (rehearsals, tests). When the on-chain pacing speed is set, it is used and
// the chain refuses early items (TapeDriver.Early). After an interruption, --rebase-after N shifts the on-chain clock
// by the lag (if it exceeds N seconds), so the rest of the tape keeps its speed; the shift is logged on-chain.
//
// Accounts: TAPE_DRIVER_PK (env) signs locally; otherwise --from <address> sends through the node (anvil's unlocked
// accounts). No key is ever read from a file or the command line.
//
// Usage: npx tsx tape/driver.ts --rpc <url> --driver <address> --tape <encoded.hex> [--speed 1] [--open] [--close]
//                               [--from <address>] [--max-batch 20] [--max-gas 12000000] [--max-items n]
//                               [--rebase-after seconds]

import {
  createPublicClient,
  createWalletClient,
  http,
  parseEventLogs,
  type Account,
  type Address,
  type Chain,
  type Hex,
  type PublicClient,
  type WalletClient,
} from "viem";
import { privateKeyToAccount } from "viem/accounts";

import { mergeItems, readEncoded, scheduleHash, type EncodedTape, type Item } from "./encode_frames.ts";
import { FRAME_ABI, OPEN_ABI, TICK_ABI, isMain, type Frame, type Tick } from "./tapelib.ts";

/* ---------------------------------------------------------------- TapeDriver ABI (the parts the driver uses) */

const view = (name: string, type: string) =>
  ({ type: "function", name, stateMutability: "view", inputs: [], outputs: [{ name: "", type }] }) as const;

export const TAPE_DRIVER_ABI = [
  view("isOpen", "bool"),
  view("tapeId", "bytes32"),
  view("tapeHash", "bytes32"),
  view("runningHash", "bytes32"),
  view("scheduleHash", "bytes32"),
  view("expectedScheduleHash", "bytes32"),
  view("nextSeq", "uint64"),
  view("nextTickNo", "uint64"),
  view("openedAt", "uint64"),
  view("clockOffset", "uint64"),
  view("fromTime", "uint64"),
  view("paceSpeed", "uint32"),
  view("logCount", "uint64"),
  {
    type: "function",
    name: "openTape",
    stateMutability: "nonpayable",
    inputs: [{ name: "p", ...OPEN_ABI }],
    outputs: [],
  },
  {
    type: "function",
    name: "advance",
    stateMutability: "nonpayable",
    inputs: [
      { name: "frames", type: "tuple[]", components: FRAME_ABI.components },
      { name: "ticks", type: "tuple[]", components: TICK_ABI.components },
    ],
    outputs: [],
  },
  { type: "function", name: "closeTape", stateMutability: "nonpayable", inputs: [], outputs: [] },
  {
    type: "function",
    name: "setExpectedSchedule",
    stateMutability: "nonpayable",
    inputs: [{ name: "h", type: "bytes32" }],
    outputs: [],
  },
  {
    type: "function",
    name: "shiftClock",
    stateMutability: "nonpayable",
    inputs: [{ name: "seconds_", type: "uint64" }],
    outputs: [],
  },
  {
    type: "event",
    name: "TapeClosed",
    inputs: [
      { name: "tapeId", type: "bytes32", indexed: true },
      { name: "runningHash", type: "bytes32", indexed: false },
      { name: "hashMatches", type: "bool", indexed: false },
      { name: "frames", type: "uint64", indexed: false },
      { name: "logs", type: "uint64", indexed: false },
      { name: "ticks", type: "uint64", indexed: false },
    ],
  },
  {
    type: "event",
    name: "TapeAttested",
    inputs: [
      { name: "tapeId", type: "bytes32", indexed: true },
      { name: "scheduleHash", type: "bytes32", indexed: false },
      { name: "scheduleMatches", type: "bool", indexed: false },
    ],
  },
] as const;

/* ---------------------------------------------------------------- options and state */

export interface DriverOptions {
  rpc: string;
  driver: Address;
  /** Path to encoded.hex, or an already decoded tape. */
  tape: string | EncodedTape;
  /** Tape seconds per wall-clock second; 0 = no waiting. Ignored for due times when on-chain pacing is set. */
  speed: number;
  from?: Address;
  privateKey?: Hex;
  open?: boolean;
  close?: boolean;
  maxBatchItems?: number;
  /** Gas budget per transaction, by the driver's own estimate (logs x triplets). */
  maxBatchGas?: number;
  /** Stop after applying this many items (rehearsing an interruption). */
  maxItems?: number;
  /** If the first pending item is late by more than this many seconds, shift the on-chain clock by the lag. */
  rebaseAfter?: number;
  log?: (msg: string) => void;
  now?: () => number;
  sleep?: (ms: number) => Promise<void>;
  /** Retries of a failed batch before giving up. */
  retries?: number;
  /** Receipt polling interval in ms (default 1000; a local node can take 20). */
  pollMs?: number;
}

export interface ChainState {
  isOpen: boolean;
  tapeId: Hex;
  nextSeq: bigint;
  nextTickNo: bigint;
  openedAt: bigint;
  clockOffset: bigint;
  fromTime: bigint;
  paceSpeed: number;
}

export interface DriverResult {
  applied: number;
  transactions: Hex[];
  done: boolean;
  closed?: { hashMatches: boolean; runningHash: Hex; scheduleMatches?: boolean; scheduleHash?: Hex };
  state: ChainState;
}

/** Wall-clock due time (seconds) of an item. */
export function dueAt(item: Item, s: ChainState, speed: number): number {
  const tapeTime = item.kind === "frame" ? item.frame.tapeTime : item.tick.tapeTime;
  const pace = s.paceSpeed > 0 ? s.paceSpeed : speed;
  if (pace <= 0) return 0;
  return Number(s.openedAt + s.clockOffset) + Number(tapeTime - s.fromTime) / pace;
}

/** Items not yet applied on-chain, in application order. */
export function pendingItems(tape: EncodedTape, s: ChainState): Item[] {
  return mergeItems(tape).filter((it) =>
    it.kind === "frame" ? it.frame.seq >= s.nextSeq : it.tick.tickNo >= s.nextTickNo,
  );
}

/** Rough gas of an item, for sizing batches (measured: a 50-log burst frame with 4 triplets, probe and meter
 * costs about 6.2M; a tick with true-ups about 0.5M). The transaction's gas limit comes from eth_estimateGas. */
export function itemGas(it: Item): number {
  if (it.kind === "tick") return 600_000;
  return 300_000 + it.frame.logs.length * 150_000;
}

/** EIP-7825 caps a transaction at 2^24 gas; stay just under it. */
export const TX_GAS_CAP = 16_700_000n;

/** Splits the due prefix of `items` into one batch within the item and gas budgets (at least one item). */
export function takeBatch(items: Item[], dueCount: number, maxItems: number, maxGas: number): Item[] {
  const out: Item[] = [];
  let gas = 0;
  for (let i = 0; i < Math.min(dueCount, items.length); i++) {
    const g = itemGas(items[i]);
    if (out.length > 0 && (out.length >= maxItems || gas + g > maxGas)) break;
    out.push(items[i]);
    gas += g;
  }
  return out;
}

export async function readState(pc: PublicClient, driver: Address): Promise<ChainState> {
  const r = (functionName: string) =>
    pc.readContract({ address: driver, abi: TAPE_DRIVER_ABI, functionName: functionName as never }) as Promise<unknown>;
  const [isOpen, tapeId, nextSeq, nextTickNo, openedAt, clockOffset, fromTime, paceSpeed] = await Promise.all([
    r("isOpen"),
    r("tapeId"),
    r("nextSeq"),
    r("nextTickNo"),
    r("openedAt"),
    r("clockOffset"),
    r("fromTime"),
    r("paceSpeed"),
  ]);
  return {
    isOpen: isOpen as boolean,
    tapeId: tapeId as Hex,
    nextSeq: nextSeq as bigint,
    nextTickNo: nextTickNo as bigint,
    openedAt: openedAt as bigint,
    clockOffset: clockOffset as bigint,
    fromTime: fromTime as bigint,
    paceSpeed: Number(paceSpeed),
  };
}

/* ---------------------------------------------------------------- the run */

export async function runDriver(opts: DriverOptions): Promise<DriverResult> {
  const log = opts.log ?? ((m: string) => console.log(`[tape-driver] ${m}`));
  const now = opts.now ?? (() => Date.now() / 1000);
  const sleep = opts.sleep ?? ((ms: number) => new Promise<void>((res) => setTimeout(res, ms)));
  const maxBatchItems = opts.maxBatchItems ?? 20;
  const maxBatchGas = opts.maxBatchGas ?? 12_000_000;
  const retries = opts.retries ?? 5;
  const tape = typeof opts.tape === "string" ? readEncoded(opts.tape) : opts.tape;

  const transport = http(opts.rpc, { timeout: 120_000 });
  const pollingInterval = opts.pollMs ?? 1000;
  const pc = createPublicClient({ transport, pollingInterval }) as PublicClient;
  const chainId = await pc.getChainId();
  const chain = { id: chainId, name: `chain-${chainId}`, nativeCurrency: { name: "ETH", symbol: "ETH", decimals: 18 }, rpcUrls: { default: { http: [opts.rpc] } } } as Chain;
  let account: Account | Address;
  if (opts.privateKey) account = privateKeyToAccount(opts.privateKey);
  else if (opts.from) account = opts.from;
  else throw new Error("no account: set TAPE_DRIVER_PK or pass --from");
  const wc = createWalletClient({ account, chain, transport, pollingInterval }) as WalletClient;
  const sender = typeof account === "string" ? account : account.address;

  const send = async (
    functionName: "openTape" | "advance" | "closeTape" | "shiftClock" | "setExpectedSchedule",
    args: unknown[],
    gas?: bigint,
  ) => {
    const hash = await wc.writeContract({
      address: opts.driver,
      abi: TAPE_DRIVER_ABI,
      functionName,
      args: args as never,
      account: (typeof account === "string" ? account : account) as never,
      chain,
      gas,
    });
    const receipt = await pc.waitForTransactionReceipt({ hash, timeout: 300_000 });
    return { hash, receipt };
  };

  let state = await readState(pc, opts.driver);
  if (!state.isOpen) {
    if (state.tapeId === tape.open.tapeId && state.nextSeq > 0n) {
      log("this tape was already played and closed on this driver");
      return { applied: 0, transactions: [], done: true, state };
    }
    if (!opts.open) throw new Error("no tape is open on the driver (pass --open)");
    // The schedule hash (truth + frame timing) this tape must reproduce; the same value is committed in PreRegistry
    // next to the tape hash. TapeAttested reports the comparison at close.
    const expected = scheduleHash(tape);
    log(`expected schedule hash ${expected}`);
    const set = await send("setExpectedSchedule", [expected]);
    if (set.receipt.status !== "success") throw new Error(`setExpectedSchedule reverted (${set.receipt.transactionHash})`);
    log(`opening ${tape.open.label}`);
    const { receipt } = await send("openTape", [tape.open], 20_000_000n);
    if (receipt.status !== "success") throw new Error(`openTape reverted (${receipt.transactionHash})`);
    state = await readState(pc, opts.driver);
  } else if (state.tapeId !== tape.open.tapeId) {
    throw new Error(`another tape is open on the driver (${state.tapeId})`);
  }
  if (state.paceSpeed > 0 && opts.speed > 0 && state.paceSpeed !== opts.speed) {
    log(`on-chain pacing is ${state.paceSpeed}x; using it instead of --speed ${opts.speed}`);
  }

  let items = pendingItems(tape, state);
  log(`resuming at frame ${state.nextSeq}, tick ${state.nextTickNo}: ${items.length} items left (from ${sender})`);

  if (opts.rebaseAfter !== undefined && items.length > 0) {
    const lag = now() - dueAt(items[0], state, opts.speed);
    if (lag > opts.rebaseAfter && (state.paceSpeed > 0 || opts.speed > 0)) {
      const shift = BigInt(Math.floor(lag));
      log(`behind schedule by ${lag.toFixed(0)} s: shifting the on-chain clock by ${shift} s`);
      await send("shiftClock", [shift]);
      state = await readState(pc, opts.driver);
    }
  }

  const transactions: Hex[] = [];
  let applied = 0;
  let failures = 0;
  // On-chain pacing compares against block.timestamp, which can trail the local clock: keep a second of margin.
  const margin = state.paceSpeed > 0 ? 1 : 0;
  let maxBatch = maxBatchItems;
  while (items.length > 0 && (opts.maxItems === undefined || applied < opts.maxItems)) {
    const t = now();
    const wait = dueAt(items[0], state, opts.speed) + margin - t;
    if (wait > 0) {
      await sleep(Math.min(wait, 30) * 1000);
      continue;
    }
    let dueCount = 0;
    while (dueCount < items.length && dueAt(items[dueCount], state, opts.speed) + margin <= t) dueCount++;
    let batch = takeBatch(items, dueCount, maxBatch, maxBatchGas);
    if (opts.maxItems !== undefined) batch = batch.slice(0, opts.maxItems - applied);
    const frames: Frame[] = batch.filter((b) => b.kind === "frame").map((b) => (b as { frame: Frame }).frame);
    const ticks: Tick[] = batch.filter((b) => b.kind === "tick").map((b) => (b as { tick: Tick }).tick);
    try {
      const est = await pc.estimateContractGas({
        address: opts.driver,
        abi: TAPE_DRIVER_ABI,
        functionName: "advance",
        args: [frames, ticks] as never,
        account: sender,
      });
      if (est > TX_GAS_CAP && batch.length > 1) {
        // Too much for one transaction: halve the batch budget and try again (no failure counted).
        maxBatch = Math.max(1, Math.floor(batch.length / 2));
        continue;
      }
      const gas = est * 5n / 4n > TX_GAS_CAP ? TX_GAS_CAP : est * 5n / 4n;
      const { hash, receipt } = await send("advance", [frames, ticks], gas);
      if (receipt.status !== "success") throw new Error(`advance reverted (${hash})`);
      transactions.push(hash);
      maxBatch = maxBatchItems;
      applied += batch.length;
      items = items.slice(batch.length);
      failures = 0;
      const last = batch[batch.length - 1];
      log(
        `applied ${frames.length} frame(s), ${ticks.length} tick(s) up to ${last.kind} ${
          last.kind === "frame" ? `seq ${last.frame.seq}` : `#${last.tick.tickNo}`
        } (gas ${receipt.gasUsed}) ${hash}`,
      );
    } catch (e) {
      failures++;
      log(`batch failed (${failures}/${retries}): ${(e as Error).message.split("\n")[0]}`);
      if (failures > retries) throw e;
      await sleep(Math.min(2 ** failures, 30) * 1000);
      // The chain is the source of truth: re-read it and recompute what is left.
      state = await readState(pc, opts.driver);
      items = pendingItems(tape, state);
    }
  }

  let closed: DriverResult["closed"];
  const done = items.length === 0;
  if (done && opts.close) {
    const { receipt } = await send("closeTape", []);
    const ev = parseEventLogs({ abi: TAPE_DRIVER_ABI, logs: receipt.logs, eventName: "TapeClosed" })[0];
    if (ev) {
      closed = { hashMatches: ev.args.hashMatches, runningHash: ev.args.runningHash };
      log(`closed: running hash ${ev.args.runningHash} ${ev.args.hashMatches ? "matches" : "DOES NOT match"} the committed tape hash (logs)`);
    }
    const at = parseEventLogs({ abi: TAPE_DRIVER_ABI, logs: receipt.logs, eventName: "TapeAttested" })[0];
    if (at && closed) {
      closed.scheduleMatches = at.args.scheduleMatches;
      closed.scheduleHash = at.args.scheduleHash;
      log(`closed: schedule hash ${at.args.scheduleHash} ${at.args.scheduleMatches ? "matches" : "DOES NOT match"} the expected one (truth and timing)`);
    }
  }
  state = await readState(pc, opts.driver);
  return { applied, transactions, done, closed, state };
}

/* ---------------------------------------------------------------- CLI */

function parseArgs(argv: string[]): DriverOptions {
  const o: Partial<DriverOptions> = { speed: 1 };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    const next = () => argv[++i];
    if (a === "--rpc") o.rpc = next();
    else if (a === "--driver") o.driver = next() as Address;
    else if (a === "--tape") o.tape = next();
    else if (a === "--speed") o.speed = Number(next());
    else if (a === "--from") o.from = next() as Address;
    else if (a === "--open") o.open = true;
    else if (a === "--close") o.close = true;
    else if (a === "--max-batch") o.maxBatchItems = Number(next());
    else if (a === "--max-gas") o.maxBatchGas = Number(next());
    else if (a === "--max-items") o.maxItems = Number(next());
    else if (a === "--rebase-after") o.rebaseAfter = Number(next());
    else if (a === "--poll-ms") o.pollMs = Number(next());
    else throw new Error(`unknown argument ${a}`);
  }
  if (!o.rpc || !o.driver || !o.tape) throw new Error("usage: driver.ts --rpc <url> --driver <address> --tape <encoded.hex> [options]");
  const pk = process.env.TAPE_DRIVER_PK as Hex | undefined;
  if (pk) o.privateKey = pk;
  return o as DriverOptions;
}

if (isMain(import.meta.url)) {
  runDriver(parseArgs(process.argv.slice(2)))
    .then((r) => {
      console.log(JSON.stringify({ applied: r.applied, done: r.done, closed: r.closed, nextSeq: r.state.nextSeq.toString(), nextTickNo: r.state.nextTickNo.toString() }));
    })
    .catch((e) => {
      console.error(e);
      process.exit(1);
    });
}
