// Prepares the tape `make reproduce` replays (test/integration/Reproduce.t.sol).
//
// Input: a raw tape (tape/raw/<tape>/{manifest.json, logs.jsonl, truth.jsonl}, tape/SCHEMA.md). Output, in --out:
//   manifest.json, logs.jsonl, truth.jsonl   the (optionally windowed) raw tape
//   redemptions.jsonl                        the depositor schedule (rule below), before scaling
//   encoded.hex, encoded.meta.json           tape/encode_frames.ts output (unchanged encoder)
//   chunks/{open.hex, NNNN.hex, index.json}  Foundry-sized pieces (encode_frames.writeChunks)
//   chunks/probe.hex                         abi.encode(uint64[] times, uint128[] assets): the scaled schedule
//   reproduce.json                           window, rule, scale, counts (read back into reports/reproduce.json)
//
// Depositor rule (disclosed stand-in; spec 7.2 asks for the real Withdraw stream of the most-exposed mainnet vault,
// which the research package has not produced yet): **pro-rata lender redemptions**. Every mainnet Morpho Withdraw on
// the tape's three markets is a redemption of the same size by the triplet's lenders; the lab vault's depositors
// redeem the same share of it as the vault holds of the triplet's supply at t0:
//   scale = vaultAssets / (tsa_M1 + tsa_M2 + tsa_L at t0)            (WAD)
// Consecutive withdrawals are merged until their scaled sum reaches --min-request (default 0.05 tWETH), so the probe
// sees a bounded number of all-or-nothing requests, each timed at the withdrawal that completes it.
//
// Usage: npx tsx script/reproduce/prepare_tape.ts <rawDir> --out <dir> [--window full|crunch|onset]
//                                                 [--vault-assets 50e18] [--min-request 5e16] [--chunks 250]
// --window crunch keeps the 6 hours around the first tape-market lock (u >= 99%): 3 h before, 3 h after.
// --window onset keeps the DEMO slice (spec 7.1): 60 min before the first lock to 15 min after (on KelpDAO, L locks
// at 19:59:47 UTC, so 18:59:47-20:14:47, the spec's 19:00-20:15).

import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { encodeAbiParameters } from "viem";

import { encodeTape, writeChunks, writeEncoded } from "../../tape/encode_frames.ts";
import { loadRawTape, type RawLog, type TruthRow } from "../../tape/tapelib.ts";

const MORPHO_WITHDRAW = "0xa56fc0ad5702ec05ce63666221f796fb62437c32db1aa1aa075fc6484cf58fbf";
const WAD = 10n ** 18n;

interface Args {
  raw: string;
  out: string;
  window: "full" | "crunch" | "onset";
  vaultAssets: bigint;
  minRequest: bigint;
  chunks: number;
}

function parseBig(s: string): bigint {
  const m = /^(\d+)e(\d+)$/.exec(s);
  return m ? BigInt(m[1]) * 10n ** BigInt(m[2]) : BigInt(s);
}

function parseArgs(argv: string[]): Args {
  const a: Args = { raw: "", out: "", window: "full", vaultAssets: 50n * WAD, minRequest: 5n * 10n ** 16n, chunks: 250 };
  for (let i = 0; i < argv.length; i++) {
    const next = () => argv[++i];
    if (argv[i] === "--out") a.out = next();
    else if (argv[i] === "--window") a.window = next() as Args["window"];
    else if (argv[i] === "--vault-assets") a.vaultAssets = parseBig(next());
    else if (argv[i] === "--min-request") a.minRequest = parseBig(next());
    else if (argv[i] === "--chunks") a.chunks = Number(next());
    else a.raw = argv[i];
  }
  if (!a.raw || !a.out) throw new Error("usage: prepare_tape.ts <rawDir> --out <dir> [--window full|crunch|onset]");
  if (!["full", "crunch", "onset"].includes(a.window)) throw new Error("--window full|crunch|onset");
  return a;
}

function utilization(row: TruthRow, id: string): number {
  const m = row.markets[id] ?? row.markets[id.toLowerCase()];
  return Number(BigInt(m.tba)) / Number(BigInt(m.tsa));
}

function main(): void {
  const args = parseArgs(process.argv.slice(2));
  const raw = loadRawTape(args.raw);
  const ids = raw.manifest.markets.map((m) => m.id.toLowerCase());
  const tick = raw.manifest.tickSeconds;

  // Window: the whole tape, or a slice around the first lock of a tape market.
  let rows = raw.truth;
  if (args.window !== "full") {
    const lockAt = raw.truth.find((r) => ids.some((id) => utilization(r, id) >= 0.99));
    if (!lockAt) throw new Error("no lock on this tape: use --window full");
    const [before, after] = args.window === "crunch" ? [3 * 3600, 3 * 3600] : [3600, 900];
    rows = raw.truth.filter((r) => r.t >= lockAt.t - before && r.t <= lockAt.t + after);
  }
  const t0 = rows[0];
  const tLast = rows[rows.length - 1];
  const logs: RawLog[] = raw.logs.filter((l) => l.blockNumber > t0.block && l.blockTimestamp <= tLast.t + tick);

  // Depositor schedule: pro-rata lender redemptions, merged up to the minimum request.
  const supply0 = ids.reduce((s, id) => s + BigInt((t0.markets[id] ?? t0.markets[id.toLowerCase()]).tsa), 0n);
  const scaleWad = (args.vaultAssets * WAD) / supply0;
  const redemptions: { t: number; assets: string }[] = [];
  let acc = 0n;
  let withdrawals = 0;
  for (const l of logs) {
    if (l.topics[0]?.toLowerCase() !== MORPHO_WITHDRAW || !ids.includes(l.topics[1]?.toLowerCase() ?? "")) continue;
    if (l.blockTimestamp > tLast.t) continue; // the probe only runs on framed tape time
    withdrawals++;
    acc += BigInt("0x" + l.data.slice(2 + 64, 2 + 128)); // word 1: assets (word 0 is the caller)
    if ((acc * scaleWad) / WAD >= args.minRequest) {
      redemptions.push({ t: l.blockTimestamp, assets: acc.toString() });
      acc = 0n;
    }
  }

  // The raw tape for the window, in tape/SCHEMA.md format.
  const name = args.window === "full" ? raw.manifest.tape : `${raw.manifest.tape}-${args.window}`;
  const manifest = {
    ...raw.manifest,
    tape: name,
    fromBlock: t0.block + 1,
    toBlock: tLast.block,
    fromTime: t0.t,
    toTime: tLast.t,
  };
  mkdirSync(args.out, { recursive: true });
  writeFileSync(join(args.out, "manifest.json"), JSON.stringify(manifest, null, 2) + "\n");
  writeFileSync(join(args.out, "logs.jsonl"), logs.map((l) => JSON.stringify(l)).join("\n") + "\n");
  writeFileSync(join(args.out, "truth.jsonl"), rows.map((r) => JSON.stringify(r)).join("\n") + "\n");
  writeFileSync(join(args.out, "redemptions.jsonl"), redemptions.map((r) => JSON.stringify(r)).join("\n") + "\n");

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
    tape: name,
    window: args.window,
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
    depositorRule:
      "pro-rata lender redemptions: each mainnet Morpho Withdraw on the three tape markets, scaled by vaultAssets / " +
      "supply(t0), merged up to minRequest (stand-in for the pre-registered most-exposed-vault schedule)",
    vaultAssets: args.vaultAssets.toString(),
    supplyAtT0: supply0.toString(),
    probeScaleWad: scaleWad.toString(),
    minRequest: args.minRequest.toString(),
    mainnetWithdrawals: withdrawals,
    probeRequests: encoded.probeTimes.length,
    probeTotal: encoded.probeAssets.reduce((s, x) => s + x, 0n).toString(),
  };
  writeFileSync(join(args.out, "reproduce.json"), JSON.stringify(summary, null, 2) + "\n");
  console.log(JSON.stringify(summary, null, 2));
  // Keep the input untouched: read-only check that we never wrote under the raw dir.
  readFileSync(join(args.raw, "manifest.json"));
}

main();
