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
// Accounts: --account <name> signs with a foundry keystore (~/.foundry/keystores/<name>, Web3 secret-storage v3,
// scrypt or pbkdf2, as `cast wallet import` writes it): the password is prompted on the terminal with hidden input and
// the key is decrypted in this process, used to sign, and never written, logged or passed on (keystoreAccount says
// which buffers are zeroed and which copies JavaScript cannot zero). Otherwise --from <address> sends through the node
// (anvil's unlocked accounts; a public RPC has none). No key is read from the environment, a file other than the
// keystore, or the command line: TAPE_DRIVER_PK is refused, and so is any raw-key flag (--private-key, --pk, --key,
// --mnemonic and their variants, in any letter case, as --flag value or --flag=value). No argument error shows a value.
//
// Usage: npx tsx tape/driver.ts --rpc <url> --driver <address> --tape <encoded.hex> [--speed 1] [--open] [--close]
//                               [--account <keystore name> | --from <address>] [--max-batch 20] [--max-gas 12000000]
//                               [--max-items n] [--rebase-after seconds] [--poll-ms 1000]
//
// O4 on Base Sepolia (docs/operations.md section 0.4), once `make mini` has prepared the window in
// reports/tmp/mini-kelpdao and the Mini's wiring has run: the probe's schedule and seal (cast, the operator's keystore),
// a read-only check that the sealed hash is the file's (the two hashes printed must be equal), then the window's tape
// at 1x. After any interruption rerun the last command: it resumes from the chain's nextSeq and nextTickNo. The same
// lines are in `O4_USAGE` below and in `--help`:
//
//   PROBE=$(jq -r .probe reports/deployments/mini-base.json)
//   DRIVER=$(jq -r .driver reports/deployments/mini-base.json)
//   cast send $PROBE --data $(cast concat-hex $(cast sig 'schedule(uint64[],uint128[])') $(cat reports/tmp/mini-kelpdao/chunks/probe.hex)) --rpc-url $BASE_SEPOLIA_RPC --account deployer
//   cast send $PROBE 'seal()' --rpc-url $BASE_SEPOLIA_RPC --account deployer
//   cast call $PROBE 'scheduleHash()(bytes32)' --rpc-url $BASE_SEPOLIA_RPC
//   cast keccak $(cat reports/tmp/mini-kelpdao/chunks/probe.hex)
//   npx tsx tape/driver.ts --rpc $BASE_SEPOLIA_RPC --driver $DRIVER --tape reports/tmp/mini-kelpdao/encoded.hex --speed 1 --open --close --rebase-after 60 --account deployer

import { createDecipheriv, pbkdf2 as pbkdf2Cb, scrypt as scryptCb, timingSafeEqual } from "node:crypto";
import { existsSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";
import { promisify } from "node:util";
import {
  bytesToHex,
  createPublicClient,
  createWalletClient,
  hexToBytes,
  http,
  keccak256,
  parseEventLogs,
  type Account,
  type Address,
  type Chain,
  type Hex,
  type LocalAccount,
  type PublicClient,
  type WalletClient,
} from "viem";
import { privateKeyToAccount } from "viem/accounts";

import { mergeItems, readEncoded, scheduleHash, type EncodedTape, type Item } from "./encode_frames.ts";
import { FRAME_ABI, OPEN_ABI, TICK_ABI, isMain, type Frame, type Tick } from "./tapelib.ts";

/** O4's commands on Base Sepolia (the header above): probe schedule and seal, the hash check, the window's tape. */
export const O4_USAGE = `PROBE=$(jq -r .probe reports/deployments/mini-base.json)
DRIVER=$(jq -r .driver reports/deployments/mini-base.json)
cast send $PROBE --data $(cast concat-hex $(cast sig 'schedule(uint64[],uint128[])') $(cat reports/tmp/mini-kelpdao/chunks/probe.hex)) --rpc-url $BASE_SEPOLIA_RPC --account deployer
cast send $PROBE 'seal()' --rpc-url $BASE_SEPOLIA_RPC --account deployer
cast call $PROBE 'scheduleHash()(bytes32)' --rpc-url $BASE_SEPOLIA_RPC
cast keccak $(cat reports/tmp/mini-kelpdao/chunks/probe.hex)
npx tsx tape/driver.ts --rpc $BASE_SEPOLIA_RPC --driver $DRIVER --tape reports/tmp/mini-kelpdao/encoded.hex --speed 1 --open --close --rebase-after 60 --account deployer`;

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
  /** Sends through the node (an unlocked account: anvil). */
  from?: Address;
  /** Signs locally: the CLI builds it from a foundry keystore (`keystoreAccount`); there is no raw-key option. */
  account?: LocalAccount;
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

  if (opts.account && opts.from) throw new Error("pass --account or --from, not both");
  let account: Account | Address;
  if (opts.account) account = opts.account;
  else if (opts.from) account = opts.from;
  else throw new Error(NO_ACCOUNT);
  const transport = http(opts.rpc, { timeout: 120_000 });
  const pollingInterval = opts.pollMs ?? 1000;
  const pc = createPublicClient({ transport, pollingInterval }) as PublicClient;
  const chainId = await pc.getChainId();
  const chain = { id: chainId, name: `chain-${chainId}`, nativeCurrency: { name: "ETH", symbol: "ETH", decimals: 18 }, rpcUrls: { default: { http: [opts.rpc] } } } as Chain;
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
    // openTape costs about 3.5M (fork-measured); its limit stays under EIP-7825's 2^24 per-transaction cap, which
    // Base Sepolia enforces ("gas limit too high" above it).
    const { receipt } = await send("openTape", [tape.open], TX_GAS_CAP);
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

/* ---------------------------------------------------------------- keystore signer (foundry --account) */

const NO_ACCOUNT =
  "no account: pass --account <keystore name> (a foundry keystore in ~/.foundry/keystores; the password is prompted), " +
  "or --from <address> on a local node with unlocked accounts";

/** Why the environment key is refused (the project's rule: keys only through a keystore with a password prompt). */
export const ENV_KEY_REFUSED =
  "TAPE_DRIVER_PK is set: the driver no longer reads a key from the environment. Unset it (unset TAPE_DRIVER_PK) and " +
  "sign with a foundry keystore instead: --account deployer (the password is prompted on the terminal).";

/** The default foundry keystore folder (`cast wallet import <name> --interactive` writes there). */
export const KEYSTORE_DIR = join(homedir(), ".foundry", "keystores");

/**
 * The keystore file of `--account <name>`: a bare name in `dir` (no paths, as foundry's own `--account`). A rejected
 * name is not shown (it may be a key or a seed phrase typed in the wrong place), and a name that looks like a raw key
 * (32 or more bytes of hex) is refused before it can reach a "no keystore" message.
 */
export function keystorePath(name: string, dir: string = KEYSTORE_DIR): string {
  if (/^(0x)?[0-9a-fA-F]{64,}$/.test(name)) {
    throw new Error("--account takes a keystore name, not a key (the value is not shown): keys stay in the keystore");
  }
  if (!/^[A-Za-z0-9_][A-Za-z0-9._-]*$/.test(name)) {
    throw new Error(`--account takes a keystore name from ${dir} (cast wallet list), not a path (the value is not shown)`);
  }
  return join(dir, name);
}

interface KdfScrypt {
  dklen: number;
  n: number;
  r: number;
  p: number;
  salt: string;
}
interface KdfPbkdf2 {
  dklen: number;
  c: number;
  prf: string;
  salt: string;
}
interface CryptoV3 {
  cipher: string;
  cipherparams: { iv: string };
  ciphertext: string;
  kdf: string;
  kdfparams: KdfScrypt | KdfPbkdf2;
  mac: string;
}

const scryptAsync = promisify(scryptCb) as (
  password: Buffer,
  salt: Buffer,
  keylen: number,
  options: { N: number; r: number; p: number; maxmem: number },
) => Promise<Buffer>;
const pbkdf2Async = promisify(pbkdf2Cb);

const unhex = (h: string, what: string): Buffer => {
  const s = h.startsWith("0x") ? h.slice(2) : h;
  if (!/^([0-9a-fA-F]{2})*$/.test(s)) throw new Error(`keystore: ${what} is not hex`);
  return Buffer.from(s, "hex");
};

/**
 * Decrypts a Web3 secret-storage v3 keystore (geth, foundry's `cast wallet import`): the key derived by scrypt or
 * pbkdf2 (hmac-sha256) from the password, the MAC keccak256(derived[16..32] ++ ciphertext) checked in constant time,
 * then aes-128-ctr with derived[0..16]. Node's crypto (OpenSSL) does the KDFs and the cipher, viem's keccak256 the MAC.
 * Returns the 32-byte key in a new Uint8Array, which the caller zeroes once it is done with it (`keystoreAccount`). A
 * wrong password is a MAC mismatch.
 *
 * Zeroed here before returning or throwing: the password's UTF-8 Buffers (as typed and NFKC), the derived key, the MAC
 * input (derived[16..32] ++ ciphertext) and the decipher's output Buffers. Not zeroed, because JavaScript cannot: the
 * `password` string itself (strings are immutable and freed by the garbage collector) and any copy OpenSSL keeps inside
 * the KDF and the cipher.
 */
export async function decryptKeystore(json: string | object, password: string): Promise<Uint8Array> {
  const j = (typeof json === "string" ? JSON.parse(json) : json) as { version?: number; address?: string; crypto?: CryptoV3; Crypto?: CryptoV3 };
  if (j.version !== 3) throw new Error(`keystore: version ${j.version} (only Web3 secret-storage v3)`);
  const c = j.crypto ?? j.Crypto;
  if (!c) throw new Error("keystore: no crypto section");
  if (c.cipher !== "aes-128-ctr") throw new Error(`keystore: cipher ${c.cipher} (only aes-128-ctr)`);
  const pw = Buffer.from(password.normalize("NFKC"), "utf8");
  const pwRaw = Buffer.from(password, "utf8");
  const salt = unhex(c.kdfparams.salt, "salt");
  const dklen = c.kdfparams.dklen;
  if (!Number.isInteger(dklen) || dklen < 32) throw new Error(`keystore: dklen ${dklen} (needs at least 32)`);
  const derive = async (pass: Buffer): Promise<Buffer> => {
    if (c.kdf === "scrypt") {
      const k = c.kdfparams as KdfScrypt;
      const ok = (x: number) => Number.isInteger(x) && x > 0;
      if (!ok(k.n) || (k.n & (k.n - 1)) !== 0 || k.n < 2 || k.n > 2 ** 22 || !ok(k.r) || !ok(k.p) || k.r * k.p > 64) {
        throw new Error(`keystore: scrypt parameters out of range (n ${k.n}, r ${k.r}, p ${k.p})`);
      }
      return scryptAsync(pass, salt, dklen, { N: k.n, r: k.r, p: k.p, maxmem: 256 * k.n * k.r + 64 * 1024 * 1024 });
    }
    if (c.kdf === "pbkdf2") {
      const k = c.kdfparams as KdfPbkdf2;
      if (k.prf !== "hmac-sha256") throw new Error(`keystore: pbkdf2 prf ${k.prf} (only hmac-sha256)`);
      if (!Number.isInteger(k.c) || k.c < 1 || k.c > 10_000_000) throw new Error(`keystore: pbkdf2 count ${k.c}`);
      return pbkdf2Async(pass, salt, k.c, dklen, "sha256");
    }
    throw new Error(`keystore: kdf ${c.kdf} (only scrypt or pbkdf2)`);
  };
  const ciphertext = unhex(c.ciphertext, "ciphertext");
  const mac = unhex(c.mac, "mac");
  const macOf = (dk: Buffer) => {
    const input = Buffer.concat([dk.subarray(16, 32), ciphertext]);
    try {
      return Buffer.from(hexToBytes(keccak256(input)));
    } finally {
      input.fill(0);
    }
  };
  // The password as typed (foundry, geth), then its NFKC form (ethers) when that differs.
  const tries = pw.equals(pwRaw) ? [pwRaw] : [pwRaw, pw];
  try {
    for (const pass of tries) {
      const dk = await derive(pass);
      try {
        const m = macOf(dk);
        if (m.length !== mac.length || !timingSafeEqual(m, mac)) continue;
        const decipher = createDecipheriv("aes-128-ctr", dk.subarray(0, 16), unhex(c.cipherparams.iv, "iv"));
        const head = decipher.update(ciphertext);
        const tail = decipher.final();
        const key = Buffer.concat([head, tail]);
        head.fill(0);
        tail.fill(0);
        const out = new Uint8Array(key);
        key.fill(0);
        if (out.length !== 32) {
          out.fill(0);
          throw new Error(`keystore: the decrypted key is ${out.length} bytes, not 32`);
        }
        return out;
      } finally {
        dk.fill(0);
      }
    }
  } finally {
    pw.fill(0);
    pwRaw.fill(0);
  }
  throw new Error("keystore: wrong password (MAC mismatch)");
}

/** The minimal terminal the prompt needs (process.stdin and process.stderr, or a test's fake). */
export interface PromptIO {
  input: NodeJS.ReadableStream & { isTTY?: boolean; setRawMode?: (raw: boolean) => unknown };
  output: NodeJS.WritableStream;
}

/**
 * Reads a password from the terminal with hidden input: raw mode, nothing echoed, Enter ends it, Backspace deletes,
 * Ctrl-C aborts. Refuses without a TTY (no password file, pipe or environment variable).
 */
export function promptHidden(question: string, io: PromptIO = { input: process.stdin, output: process.stderr }): Promise<string> {
  const { input, output } = io;
  if (!input.isTTY || typeof input.setRawMode !== "function") {
    return Promise.reject(
      new Error("--account needs a terminal: the keystore password is prompted with hidden input (stdin is not a TTY)"),
    );
  }
  output.write(question);
  input.setRawMode(true);
  input.resume();
  return new Promise((resolve, reject) => {
    let pw = "";
    const finish = (err?: Error) => {
      input.removeListener("data", onData);
      input.setRawMode!(false);
      input.pause();
      output.write("\n");
      if (err) reject(err);
      else resolve(pw);
    };
    const onData = (chunk: Buffer | string) => {
      // Arrow keys and other escape sequences are not part of a password.
      const text = chunk.toString().replace(/\u001b\[[0-9;]*[A-Za-z~]/g, "");
      for (const ch of text) {
        if (ch === "\r" || ch === "\n" || ch === "\u0004") return finish();
        if (ch === "\u0003") return finish(new Error("password prompt aborted (Ctrl-C)"));
        if (ch === "\u007f" || ch === "\b") pw = pw.slice(0, -1);
        else if (ch >= " ") pw += ch;
      }
    };
    input.on("data", onData);
  });
}

/**
 * The signer of `--account <name>`: reads ~/.foundry/keystores/<name>, prompts for its password, decrypts in this
 * process and returns a viem local account. Neither the key nor the password is written, logged or passed to another
 * process.
 *
 * What is zeroed: the Buffers `decryptKeystore` lists, and the key's Uint8Array here, right after the account is
 * built. What cannot be: the password string the prompt returns, the key's hex string handed to viem's
 * `privateKeyToAccount` (JavaScript strings are immutable; the garbage collector frees them, at a time it chooses),
 * and the returned viem account object, which holds the key for signing for as long as the process keeps it.
 */
export async function keystoreAccount(
  name: string,
  opts: { dir?: string; prompt?: (question: string) => Promise<string> } = {},
): Promise<LocalAccount> {
  const path = keystorePath(name, opts.dir);
  if (!existsSync(path)) {
    throw new Error(`no keystore ${path}: list them with cast wallet list, add one with cast wallet import ${name} --interactive`);
  }
  const password = await (opts.prompt ?? promptHidden)(`Enter keystore password for ${name}: `);
  const file = JSON.parse(readFileSync(path, "utf8")) as { address?: string };
  const key = await decryptKeystore(file, password);
  let account: LocalAccount;
  try {
    account = privateKeyToAccount(bytesToHex(key));
  } finally {
    key.fill(0);
  }
  if (file.address && `0x${file.address.replace(/^0x/, "")}`.toLowerCase() !== account.address.toLowerCase()) {
    throw new Error(`keystore ${name}: the decrypted key's address is not the file's (${file.address})`);
  }
  return account;
}

/* ---------------------------------------------------------------- CLI */

export const USAGE =
  "usage: driver.ts --rpc <url> --driver <address> --tape <encoded.hex> [--speed 1] [--open] [--close]\n" +
  "                 [--account <keystore name> | --from <address>] [--max-batch 20] [--max-gas 12000000]\n" +
  "                 [--max-items n] [--rebase-after seconds] [--poll-ms 1000]\n" +
  "O4 on Base Sepolia (probe schedule and seal, check, then the window's tape at 1x):\n" +
  O4_USAGE;

/**
 * A flag that would carry a raw key or a seed phrase: `--private-key`, `--private_key`, `--privatekey`, `--pk`, `--key`,
 * `--mnemonic`, each also with a trailing `s` (forge's `--private-keys`, `--mnemonics`), with one or two dashes and in
 * any letter case, alone or followed by anything that is not a letter (`--key-file`, `--mnemonic-index`, and a key
 * glued on: `--key0x…`, `--pk:…`, `--private-key0x…`). A longer word is not one (`--keystore`, `--pkey`). Matched on
 * the flag's name, the part before any `=`; the error names the flag only through `shownName`.
 */
export const RAW_KEY_FLAG = /^--?(private[-_.]?keys?|privatekeys?|pks?|keys?|mnemonics?)(?![a-z])/i;

/** The name part of a command-line argument: everything before its first `=` (what an error may show). */
export function flagName(arg: string): string {
  const eq = arg.indexOf("=");
  return eq < 0 ? arg : arg.slice(0, eq);
}

/**
 * What an error may call argument `i`: its flag name when that name is plain (one or two dashes, then letters, `-` and
 * `_`, at most 34 characters); otherwise only its position. A key glued to a flag (`--key0x…`, `--pk:…`), a dash
 * before a key (`-0x…`) or a quoted seed phrase is never a plain name, so it is never shown.
 */
export function shownName(a: string, i: number): string {
  return /^--?[A-Za-z][A-Za-z_-]{0,31}$/.test(a) ? a : `argument #${i + 1} (not shown)`;
}

/** A value that may be a key or a seed phrase: 64 or more hex digits, or any whitespace (paths and URLs have none). */
function looksSecret(v: string): boolean {
  return /(?:0x)?[0-9a-fA-F]{64,}/.test(v) || /\s/.test(v);
}

/** Last line of defence for anything the CLI prints: 64+ hex digits (a key's length or more) are replaced. */
export function redactHex(msg: string): string {
  return msg.replace(/(?:0x)?[0-9a-fA-F]{64,}/g, "<64+ hex digits, not shown>");
}

/** `--driver` and `--from` take a 20-byte hex address; anything else (a key pasted there) is refused unshown. */
function addressArg(flag: string, v: string): Address {
  if (!/^0x[0-9a-fA-F]{40}$/.test(v)) throw new Error(`${flag} takes an address (0x and 40 hex digits); the value is not shown`);
  return v as Address;
}

/** Flags that take a value, as `--flag value` or `--flag=value`. */
const VALUE_FLAGS = new Set([
  "--rpc",
  "--driver",
  "--tape",
  "--speed",
  "--from",
  "--account",
  "--max-batch",
  "--max-gas",
  "--max-items",
  "--rebase-after",
  "--poll-ms",
]);

/**
 * The CLI's options and the keystore to sign with. Refuses TAPE_DRIVER_PK and any raw-key flag (`RAW_KEY_FLAG`, in
 * the `--flag value` and `--flag=value` forms). No argument error shows a value: an error names at most the flag,
 * never what follows its `=` nor the argument after it, and a stray argument that is not a flag is not shown at all
 * (it may be a key pasted in the wrong place).
 */
export function parseArgs(
  argv: string[],
  env: Record<string, string | undefined> = process.env,
): { opts: DriverOptions; accountName?: string } {
  if (env.TAPE_DRIVER_PK !== undefined) throw new Error(ENV_KEY_REFUSED);
  const o: Partial<DriverOptions> = { speed: 1 };
  let accountName: string | undefined;
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (!arg.startsWith("-")) {
      throw new Error(`unexpected argument #${i + 1} (not shown): every option starts with --\n${USAGE}`);
    }
    const a = flagName(arg);
    const inline = a.length < arg.length ? arg.slice(a.length + 1) : undefined;
    if (RAW_KEY_FLAG.test(a)) {
      throw new Error(
        `${shownName(a, i)} is refused (its value is not shown): keys come only from a foundry keystore (--account deployer)`,
      );
    }
    if (VALUE_FLAGS.has(a)) {
      let v = inline;
      if (v === undefined) {
        v = argv[++i];
        if (v === undefined || v.startsWith("--")) throw new Error(`${a} needs a value\n${USAGE}`);
      } else if (v === "") throw new Error(`${a} needs a value\n${USAGE}`);
      // A path or URL never holds whitespace or 64 hex digits: refuse such a value unshown (a later read or RPC error
      // would otherwise print it).
      if ((a === "--rpc" || a === "--tape") && looksSecret(v)) {
        throw new Error(`${a} takes a ${a === "--rpc" ? "URL" : "file path"}; this one looks like a key or a seed phrase (the value is not shown)`);
      }
      if (a === "--rpc") o.rpc = v;
      else if (a === "--driver") o.driver = addressArg(a, v);
      else if (a === "--tape") o.tape = v;
      else if (a === "--speed") o.speed = Number(v);
      else if (a === "--from") o.from = addressArg(a, v);
      else if (a === "--account") accountName = v;
      else if (a === "--max-batch") o.maxBatchItems = Number(v);
      else if (a === "--max-gas") o.maxBatchGas = Number(v);
      else if (a === "--max-items") o.maxItems = Number(v);
      else if (a === "--rebase-after") o.rebaseAfter = Number(v);
      else if (a === "--poll-ms") o.pollMs = Number(v);
      continue;
    }
    const known = a === "--open" || a === "--close" || a === "--help" || a === "-h";
    if (!known) {
      throw new Error(`unknown argument ${shownName(a, i)}${inline === undefined ? "" : " (its value is not shown)"}\n${USAGE}`);
    }
    if (inline !== undefined) throw new Error(`${a} takes no value (the value is not shown)\n${USAGE}`);
    if (a === "--open") o.open = true;
    else if (a === "--close") o.close = true;
    else throw new Error(USAGE);
  }
  if (!o.rpc || !o.driver || !o.tape) throw new Error(USAGE);
  if (accountName !== undefined && o.from !== undefined) throw new Error("pass --account or --from, not both");
  if (accountName !== undefined) keystorePath(accountName);
  return { opts: o as DriverOptions, accountName };
}

async function cli(): Promise<void> {
  const { opts, accountName } = parseArgs(process.argv.slice(2));
  if (accountName !== undefined) {
    opts.account = await keystoreAccount(accountName);
    console.log(`[tape-driver] keystore ${accountName}: signing as ${opts.account.address}`);
  }
  const r = await runDriver(opts);
  console.log(
    JSON.stringify({
      applied: r.applied,
      done: r.done,
      closed: r.closed,
      nextSeq: r.state.nextSeq.toString(),
      nextTickNo: r.state.nextTickNo.toString(),
    }),
  );
}

if (isMain(import.meta.url)) {
  cli().catch((e) => {
    console.error(redactHex(e instanceof Error ? e.message : String(e)));
    process.exit(1);
  });
}
