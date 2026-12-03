// Prepares a tape for the Foundry replays of build plan P4: `make reproduce` (test/integration/Reproduce.t.sol) and
// `make warmstart` (test/integration/WarmStart.t.sol, july-train; spec-v1.2 5.2, D10).
//
// Input: a raw tape (tape/raw/<tape>/{manifest.json, logs.jsonl, truth.jsonl}, tape/SCHEMA.md). When the manifest
// carries `sha256` (every tape built by research/build_tapes.py does), logs.jsonl and truth.jsonl are checked against
// it first, so a replay only runs on the committed bytes. Output, in --out:
//   manifest.json, logs.jsonl, truth.jsonl   the (optionally windowed) raw tape; the manifest's counts and sha256 are
//                                            those of the files written here, and `source` names the raw tape
//   redemptions.jsonl                        the depositor schedule (rule below), before scaling; empty with --no-schedule
//   encoded.hex, encoded.meta.json           tape/encode_frames.ts output (unchanged encoder)
//   chunks/{open.hex, NNNN.hex, index.json}  Foundry-sized pieces (encode_frames.writeChunks)
//   chunks/probe.hex                         abi.encode(uint64[] times, uint128[] assets): the scaled schedule
//   reproduce.json                           window, rule, scale, counts, tapeId / tapeHash / scheduleHash (also
//                                            written to --summary <path> when given)
//
// Depositor rule (disclosed stand-in; spec 7.2 asks for the real Withdraw stream of the most-exposed mainnet vault,
// which the research package has not produced yet): **pro-rata lender redemptions**. Every mainnet Morpho Withdraw on
// the tape's three markets is a redemption of the same size by the triplet's lenders; the lab vault's depositors
// redeem the same share of it as the vault holds of the triplet's supply at t0:
//   scale = vaultAssets / (tsa_M1 + tsa_M2 + tsa_L at t0)            (WAD)
// Consecutive withdrawals are merged until their scaled sum reaches --min-request (default 0.05 tWETH), so the probe
// sees a bounded number of all-or-nothing requests, each timed at the withdrawal that completes it.
// --no-schedule writes no depositor schedule (the warm start: july-train only trains the FR instances; no vault is
// measured on it and no WithdrawProbe schedule is sealed).
//
// Usage: npx tsx script/reproduce/prepare_tape.ts <rawDir> --out <dir> [--window full|crunch|onset] [--ticks A-B]
//                                                 [--continues <summary.json>] [--no-schedule] [--summary <path>]
//                                                 [--vault-assets 50e18] [--min-request 5e16] [--chunks 250]
// --window crunch keeps the 6 hours around the first tape-market lock (u >= 99%): 3 h before, 3 h after.
// --window onset keeps the DEMO slice (spec 7.1): 60 min before the first lock to 15 min after (on KelpDAO, L locks
// at 19:59:47 UTC, so 18:59:47-20:14:47, the spec's 19:00-20:15).
// --ticks A-B (a tick window, spec-v1.2 5.5) keeps truth rows A..B inclusive: row A is the snapshot the tape opens from
// (its TapeTick 0) and rows A+1..B become ticks 1..B-A. Logs are kept by source block, in (block of row A, block of row
// B], so adjacent windows (0-249, 249-370) partition the tape's logs exactly; nothing after tick B is framed. A window
// is a tape of its own: name `<tape>-t<A>-<B>`, hence its own tape id (encode_frames tapeIdOf(name)). It overrides
// --window. The Mini windows (orchestrator decision, 2026-12-03): `make mini-state` plays KelpDAO ticks 0-249
// (`--ticks 0-249`) and exports the state at the end of tick 249; `make mini` and `make demo` play ticks 250-370 from
// that state (`--ticks 249-370`: row 249 is the opening snapshot, ticks 1..121 are KelpDAO ticks 250..370).
// --continues <summary.json> (the adjacency check) names the summary of the window this one continues (its
// reproduce.json, or the --summary copy, e.g. reports/mini-state/tape.json). It refuses unless both windows come from
// the same source tape (name and sha256) and this window's opening row is that window's last row: the same source
// tick and the same row bytes (sha256 of the row's canonical JSON). Every summary records its `openingRow` and
// `lastRow` ({ sourceTick, block, t, sha256 }) for this check.
//
// july-train (`make warmstart`): `prepare_tape.ts tape/raw/july-train --out <dir> --no-schedule` (the whole tape: 5,400
// ticks of 80 s from 2025-07-14 00:00 UTC; spec-v1.2 5.2). It has no lock, so only --window full and --ticks apply.

import { createHash } from "node:crypto";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { pathToFileURL } from "node:url";
import { encodeAbiParameters } from "viem";

import { encodeTape, writeChunks, writeEncoded } from "../../tape/encode_frames.ts";
import { loadRawTape, type RawLog, type TruthRow } from "../../tape/tapelib.ts";

const MORPHO_WITHDRAW = "0xa56fc0ad5702ec05ce63666221f796fb62437c32db1aa1aa075fc6484cf58fbf";
const WAD = 10n ** 18n;

interface Args {
  raw: string;
  out: string;
  window: "full" | "crunch" | "onset";
  ticks: [number, number] | null;
  continues: string;
  schedule: boolean;
  summary: string;
  vaultAssets: bigint;
  minRequest: bigint;
  chunks: number;
}

function parseBig(s: string): bigint {
  const m = /^(\d+)e(\d+)$/.exec(s);
  return m ? BigInt(m[1]) * 10n ** BigInt(m[2]) : BigInt(s);
}

function parseTicks(s: string): [number, number] {
  const m = /^(\d+)-(\d+)$/.exec(s ?? "");
  if (!m) throw new Error(`--ticks A-B (e.g. 250-370), got ${s}`);
  const [a, b] = [Number(m[1]), Number(m[2])];
  if (!(b > a)) throw new Error(`--ticks: need A < B, got ${s}`);
  return [a, b];
}

export function parseArgs(argv: string[]): Args {
  const a: Args = {
    raw: "",
    out: "",
    window: "full",
    ticks: null,
    continues: "",
    schedule: true,
    summary: "",
    vaultAssets: 50n * WAD,
    minRequest: 5n * 10n ** 16n,
    chunks: 250,
  };
  for (let i = 0; i < argv.length; i++) {
    const next = () => argv[++i];
    if (argv[i] === "--out") a.out = next();
    else if (argv[i] === "--window") a.window = next() as Args["window"];
    else if (argv[i] === "--ticks") a.ticks = parseTicks(next());
    else if (argv[i] === "--continues") a.continues = next() ?? "";
    else if (argv[i] === "--no-schedule") a.schedule = false;
    else if (argv[i] === "--summary") a.summary = next();
    else if (argv[i] === "--vault-assets") a.vaultAssets = parseBig(next());
    else if (argv[i] === "--min-request") a.minRequest = parseBig(next());
    else if (argv[i] === "--chunks") a.chunks = Number(next());
    else if (argv[i].startsWith("--")) throw new Error(`unknown option ${argv[i]}`);
    else a.raw = argv[i];
  }
  if (!a.raw || !a.out) {
    throw new Error(
      "usage: prepare_tape.ts <rawDir> --out <dir> [--window full|crunch|onset] [--ticks A-B] " +
        "[--continues <summary.json>] [--no-schedule] [--summary <path>]",
    );
  }
  if (!["full", "crunch", "onset"].includes(a.window)) throw new Error("--window full|crunch|onset");
  if (argv.includes("--continues") && !a.continues) throw new Error("--continues <summary.json>");
  return a;
}

/** JSON with every object's keys sorted, so equal rows give equal bytes whatever their key order. */
function canonical(x: unknown): string {
  if (Array.isArray(x)) return `[${x.map(canonical).join(",")}]`;
  if (x !== null && typeof x === "object") {
    const o = x as Record<string, unknown>;
    return `{${Object.keys(o)
      .sort()
      .map((k) => `${JSON.stringify(k)}:${canonical(o[k])}`)
      .join(",")}}`;
  }
  return JSON.stringify(x);
}

/** A truth row as the adjacency check sees it: its tick in the source tape, block, time and sha256 (canonical JSON). */
export interface RowRef {
  sourceTick: number;
  block: number;
  t: number;
  sha256: string;
}

export function rowRef(row: TruthRow, sourceTick: number): RowRef {
  return { sourceTick, block: row.block, t: row.t, sha256: createHash("sha256").update(canonical(row)).digest("hex") };
}

/**
 * The adjacency check (--continues): `prev` is the summary of the window this one continues. Throws unless both come
 * from the same source tape (name and sha256) and this window's opening row is `prev`'s last row (same source tick,
 * same row bytes). Returns what the summary records about the window continued.
 */
export function checkAdjacent(
  prev: Record<string, unknown>,
  source: { tape: string; sha256: unknown },
  opening: RowRef,
): Record<string, unknown> {
  const last = prev.lastRow as RowRef | undefined;
  if (!last || typeof last.sha256 !== "string") {
    throw new Error("--continues: that summary has no lastRow (prepare its window again with this prepare_tape.ts)");
  }
  if (prev.sourceTape !== source.tape || canonical(prev.sourceSha256 ?? null) !== canonical(source.sha256 ?? null)) {
    throw new Error(
      `--continues: source tape ${String(prev.sourceTape)} differs from ${source.tape} (name or sha256)`,
    );
  }
  if (last.sourceTick !== opening.sourceTick) {
    throw new Error(
      `--continues: this window opens at source tick ${opening.sourceTick}, the previous one ends at ${last.sourceTick}`,
    );
  }
  if (last.sha256 !== opening.sha256 || last.block !== opening.block || last.t !== opening.t) {
    throw new Error(`--continues: the opening row (tick ${opening.sourceTick}) differs from the previous window's last row`);
  }
  return { tape: prev.tape, tapeId: prev.tapeId, ticksFrom: prev.ticksFrom, ticksTo: prev.ticksTo, lastRow: last };
}

function sha256File(path: string): string {
  return createHash("sha256").update(readFileSync(path)).digest("hex");
}

/** Checks the raw tape's files against its manifest's sha256, when the manifest has one. Throws on a mismatch. */
export function verifyRaw(dir: string): boolean {
  const manifest = JSON.parse(readFileSync(join(dir, "manifest.json"), "utf8"));
  if (!manifest.sha256) return false;
  for (const f of ["logs", "truth"] as const) {
    const got = sha256File(join(dir, `${f}.jsonl`));
    if (got !== manifest.sha256[f]) {
      throw new Error(`${dir}/${f}.jsonl: sha256 ${got} differs from the manifest's ${manifest.sha256[f]}`);
    }
  }
  return true;
}

function utilization(row: TruthRow, id: string): number {
  const m = row.markets[id] ?? row.markets[id.toLowerCase()];
  return Number(BigInt(m.tba)) / Number(BigInt(m.tsa));
}

/** Prepares the tape described by `argv` (the command line without the program name); returns the summary. */
export function prepareTape(argv: string[]): Record<string, unknown> {
  const args = parseArgs(argv);
  const verified = verifyRaw(args.raw);
  const raw = loadRawTape(args.raw);
  const ids = raw.manifest.markets.map((m) => m.id.toLowerCase());
  const tick = raw.manifest.tickSeconds;

  // Window: the whole tape, a slice around the first lock of a tape market, or truth rows A..B.
  let rows = raw.truth;
  let windowName: string = args.window;
  if (args.ticks) {
    const [a, b] = args.ticks;
    if (b >= raw.truth.length) throw new Error(`--ticks ${a}-${b}: the tape has ticks 0-${raw.truth.length - 1}`);
    rows = raw.truth.slice(a, b + 1);
    windowName = `t${a}-${b}`;
  } else if (args.window !== "full") {
    const lockAt = raw.truth.find((r) => ids.some((id) => utilization(r, id) >= 0.99));
    if (!lockAt) throw new Error("no lock on this tape: use --window full or --ticks A-B");
    const [before, after] = args.window === "crunch" ? [3 * 3600, 3 * 3600] : [3600, 900];
    rows = raw.truth.filter((r) => r.t >= lockAt.t - before && r.t <= lockAt.t + after);
  }
  const t0 = rows[0];
  const tLast = rows[rows.length - 1];
  const first = raw.truth.indexOf(t0);
  const openingRow = rowRef(t0, first);
  const lastRow = rowRef(tLast, first + rows.length - 1);
  const sourceTape = { tape: raw.manifest.tape, sha256: raw.manifest.sha256 ?? null };
  // The adjacency check, before anything is written.
  const continues = args.continues
    ? checkAdjacent(JSON.parse(readFileSync(args.continues, "utf8")), sourceTape, openingRow)
    : null;
  const logs: RawLog[] = args.ticks
    ? raw.logs.filter((l) => l.blockNumber > t0.block && l.blockNumber <= tLast.block)
    : raw.logs.filter((l) => l.blockNumber > t0.block && l.blockTimestamp <= tLast.t + tick);

  // Depositor schedule: pro-rata lender redemptions, merged up to the minimum request (none with --no-schedule).
  const supply0 = ids.reduce((s, id) => s + BigInt((t0.markets[id] ?? t0.markets[id.toLowerCase()]).tsa), 0n);
  const scaleWad = (args.vaultAssets * WAD) / supply0;
  const redemptions: { t: number; assets: string }[] = [];
  let acc = 0n;
  let withdrawals = 0;
  for (const l of args.schedule ? logs : []) {
    if (l.topics[0]?.toLowerCase() !== MORPHO_WITHDRAW || !ids.includes(l.topics[1]?.toLowerCase() ?? "")) continue;
    if (l.blockTimestamp > tLast.t) continue; // the probe only runs on framed tape time
    withdrawals++;
    acc += BigInt("0x" + l.data.slice(2 + 64, 2 + 128)); // word 1: assets (word 0 is the caller)
    if ((acc * scaleWad) / WAD >= args.minRequest) {
      redemptions.push({ t: l.blockTimestamp, assets: acc.toString() });
      acc = 0n;
    }
  }

  // The raw tape for the window, in tape/SCHEMA.md format; counts and sha256 describe the files written here.
  const name = windowName === "full" ? raw.manifest.tape : `${raw.manifest.tape}-${windowName}`;
  const jsonl = (xs: unknown[]) => xs.map((x) => JSON.stringify(x)).join("\n") + "\n";
  mkdirSync(args.out, { recursive: true });
  writeFileSync(join(args.out, "logs.jsonl"), jsonl(logs));
  writeFileSync(join(args.out, "truth.jsonl"), jsonl(rows));
  writeFileSync(join(args.out, "redemptions.jsonl"), jsonl(redemptions));
  const manifest = {
    ...raw.manifest,
    tape: name,
    fromBlock: t0.block + 1,
    toBlock: tLast.block,
    fromTime: t0.t,
    toTime: tLast.t,
    counts: { logs: logs.length, truth: rows.length },
    sha256: { logs: sha256File(join(args.out, "logs.jsonl")), truth: sha256File(join(args.out, "truth.jsonl")) },
    source: { tape: raw.manifest.tape, sha256: raw.manifest.sha256 ?? null, sha256Verified: verified },
  };
  writeFileSync(join(args.out, "manifest.json"), JSON.stringify(manifest, null, 2) + "\n");

  // The unchanged encoder, then the probe schedule beside the chunks.
  const { encoded, meta } = encodeTape(loadRawTape(args.out), { probeScaleWad: scaleWad });
  writeEncoded(encoded, meta, args.out);
  const nChunks = writeChunks(encoded, args.out, args.chunks);
  const probeHex = encodeAbiParameters(
    [{ type: "uint64[]" }, { type: "uint128[]" }],
    [encoded.probeTimes, encoded.probeAssets],
  );
  writeFileSync(join(args.out, "chunks", "probe.hex"), probeHex + "\n");

  const summary = {
    source: args.raw,
    sourceSha256Verified: verified,
    sourceTape: sourceTape.tape,
    sourceSha256: sourceTape.sha256,
    tape: name,
    window: windowName,
    ticksFrom: args.ticks ? args.ticks[0] : null,
    ticksTo: args.ticks ? args.ticks[1] : null,
    openingRow,
    lastRow,
    continues,
    fromTime: t0.t,
    toTime: tLast.t,
    ticks: rows.length - 1,
    frames: meta.frames,
    logs: meta.logs,
    chunks: nChunks,
    tapeId: meta.tapeId,
    tapeHash: meta.tapeHash,
    scheduleHash: meta.scheduleHash,
    mirrorMismatches: meta.mirrorCheck.mismatches,
    depositorRule: args.schedule
      ? "pro-rata lender redemptions: each mainnet Morpho Withdraw on the three tape markets, scaled by vaultAssets / " +
        "supply(t0), merged up to minRequest (stand-in for the pre-registered most-exposed-vault schedule)"
      : "none (--no-schedule): the replay trains the FR instances only",
    vaultAssets: args.vaultAssets.toString(),
    supplyAtT0: supply0.toString(),
    probeScaleWad: scaleWad.toString(),
    minRequest: args.minRequest.toString(),
    mainnetWithdrawals: withdrawals,
    probeRequests: encoded.probeTimes.length,
    probeTotal: encoded.probeAssets.reduce((s, x) => s + x, 0n).toString(),
  };
  const text = JSON.stringify(summary, null, 2) + "\n";
  writeFileSync(join(args.out, "reproduce.json"), text);
  if (args.summary) {
    mkdirSync(dirname(args.summary), { recursive: true });
    writeFileSync(args.summary, text);
  }
  // Keep the input untouched: read-only check that we never wrote under the raw dir.
  readFileSync(join(args.raw, "manifest.json"));
  return summary;
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  console.log(JSON.stringify(prepareTape(process.argv.slice(2)), null, 2));
}
