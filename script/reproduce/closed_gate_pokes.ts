// The closed-gate pokes behind spec-v1.2 4.1's "Effect on the warm start": july-train replayed by `make warmstart` twice,
// once with src/reactive as committed at the old commit (before phase E's closed-gate fix) and once on the new tree, each
// with WARMSTART_GATE_OUT set (test/integration/WarmStart.t.sol's closed-gate trace). This script compares the two
// traces and writes the record: per instance, each downgrade to CLOSED (tick, the epoch of its windDown publish), the
// old code's outcome at that publish's ack (RRPoked, or RRPokeSkipped and its reason) and the new code's (no attempt:
// neither event). It refuses (exit 1) unless both traces hold the same downgrades with the same windDown epochs, and the
// new code attempts no poke on any of them. No RPC, no key: it reads two JSON files and the two src/reactive trees.
//
// Usage: npx tsx script/reproduce/closed_gate_pokes.ts --old <trace.json> --new <trace.json>
//          --old-src <dir: src/reactive of the old run> --new-src <dir: src/reactive of the new run>
//          --old-commit <id> --new-commit <id> [--old-tree <words>] [--new-tree <words>]
//          [--out reports/warmstart/closed-gate-pokes.json]

import { createHash } from "node:crypto";
import { mkdirSync, readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { dirname, join, relative, resolve } from "node:path";
import { pathToFileURL } from "node:url";

/** One windDown publish of a downgrade, as WarmStart.t.sol's trace writes it. */
export interface TraceWind {
  epoch: number;
  flags: number;
  trigger: number;
  ackStatus: number | null;
  timedOut: boolean;
  poke: string;
}

export interface TraceDown {
  tick: number;
  from: number;
  reason: number;
  windDowns: TraceWind[];
}

export type Trace = Record<string, unknown> & { tape: string; ticks: number };

export const INSTANCES = ["frLab", "frBase", "frE"] as const;

/** RRPokeSkipped reasons (src/reactive/lib/FRStorage.sol, FR.SKIP_*). */
export const SKIP_REASONS: Record<number, string> = {
  1: "NOT_SET",
  2: "READ_FAILED",
  3: "RR_PAUSED",
  4: "IN_FLIGHT",
  5: "FAILURES",
  6: "ATTEMPTS",
  7: "MIN_GAP",
  8: "POKE_FAILED",
};

/** "RRPoked", "RRPokeSkipped (7 MIN_GAP)" or "no attempt" for a trace's poke field. */
export function outcomeWords(poke: string): string {
  if (poke === "RRPoked") return "RRPoked";
  if (poke === "none") return "no attempt";
  const m = /^RRPokeSkipped\((\d+)\)$/.exec(poke);
  if (!m) throw new Error(`unknown poke outcome ${poke}`);
  const r = Number(m[1]);
  return `RRPokeSkipped (${r} ${SKIP_REASONS[r] ?? "?"})`;
}

/** The git blob id of every file under `dir` (sha1 of "blob <size>\0" + content), by path relative to `dir`. */
export function blobIds(dir: string): Record<string, string> {
  const out: Record<string, string> = {};
  const walk = (d: string) => {
    for (const name of readdirSync(d).sort()) {
      const p = join(d, name);
      if (statSync(p).isDirectory()) walk(p);
      else {
        const body = readFileSync(p);
        out[relative(dir, p)] = createHash("sha1")
          .update(Buffer.concat([Buffer.from(`blob ${body.length}\0`), body]))
          .digest("hex");
      }
    }
  };
  walk(dir);
  return out;
}

/** Compares the two traces; returns the record and every reason to refuse it. */
export function compare(oldT: Trace, newT: Trace): { instances: Record<string, unknown>; problems: string[] } {
  const problems: string[] = [];
  if (oldT.tape !== newT.tape || oldT.ticks !== newT.ticks) problems.push("the two traces replayed different tapes");
  const instances: Record<string, unknown> = {};
  for (const k of INSTANCES) {
    const o = (oldT[k] ?? []) as TraceDown[];
    const n = (newT[k] ?? []) as TraceDown[];
    if (o.length !== n.length) problems.push(`${k}: ${o.length} downgrades to CLOSED (old) against ${n.length} (new)`);
    const rows = [];
    const totalsOld: Record<string, number> = {};
    const totalsNew: Record<string, number> = {};
    for (let i = 0; i < Math.min(o.length, n.length); i++) {
      const a = o[i]!;
      const b = n[i]!;
      if (a.tick !== b.tick || a.from !== b.from || a.reason !== b.reason) {
        problems.push(`${k}: downgrade ${i + 1} differs (old tick ${a.tick}, new tick ${b.tick})`);
      }
      const ea = a.windDowns.map((w) => w.epoch).join(",");
      const eb = b.windDowns.map((w) => w.epoch).join(",");
      if (ea !== eb) problems.push(`${k}: downgrade at tick ${a.tick}: windDown epochs ${ea} (old) against ${eb} (new)`);
      if (a.windDowns.length === 0) problems.push(`${k}: downgrade at tick ${a.tick} has no windDown publish`);
      for (const w of b.windDowns) {
        if (w.poke !== "none") problems.push(`${k}: new code attempted a poke at epoch ${w.epoch}: ${w.poke}`);
      }
      const first = a.windDowns[0];
      const firstNew = b.windDowns[0];
      const old = first ? outcomeWords(first.poke) : "no windDown publish";
      const neu = firstNew ? outcomeWords(firstNew.poke) : "no windDown publish";
      totalsOld[old] = (totalsOld[old] ?? 0) + 1;
      totalsNew[neu] = (totalsNew[neu] ?? 0) + 1;
      rows.push({
        tick: a.tick,
        epoch: first?.epoch ?? null,
        from: a.from,
        reason: a.reason,
        ackStatus: first?.ackStatus ?? null,
        old,
        new: neu,
        ...(a.windDowns.length > 1 || b.windDowns.length > 1
          ? {
              resends: a.windDowns.slice(1).map((w, j) => ({
                epoch: w.epoch,
                old: outcomeWords(w.poke),
                new: outcomeWords(b.windDowns[j + 1]?.poke ?? "none"),
              })),
            }
          : {}),
      });
    }
    instances[k] = { downgradesToClosed: rows.length, totals: { old: totalsOld, new: totalsNew }, downgrades: rows };
  }
  return { instances, problems };
}

function main(argv: string[]): number {
  const a: Record<string, string> = {};
  for (let i = 0; i < argv.length; i++) {
    const k = argv[i]!;
    if (!k.startsWith("--") || i + 1 >= argv.length) throw new Error(`bad argument ${k}`);
    a[k.slice(2)] = argv[++i]!;
  }
  for (const k of ["old", "new", "old-src", "new-src", "old-commit", "new-commit"]) {
    if (!a[k]) throw new Error(`--${k} is required`);
  }
  const out = resolve(a.out ?? "reports/warmstart/closed-gate-pokes.json");
  const oldT = JSON.parse(readFileSync(a.old!, "utf8")) as Trace;
  const newT = JSON.parse(readFileSync(a.new!, "utf8")) as Trace;
  const { instances, problems } = compare(oldT, newT);
  if (problems.length > 0) {
    for (const p of problems) console.error(p);
    return 1;
  }
  const record = {
    note:
      "spec-v1.2 4.1, 'Effect on the warm start': each downgrade to CLOSED in the july-train warm start (REPLAY in " +
      "Foundry, not live), with what its windDown publish's ack did about the instance's RR under the old code and " +
      "under the new code. tick = the tick whose hop B made the downgrade; epoch = its windDown publish (trigger " +
      "P_WIND); ackStatus = FR's AckReceived status (0 Stored, 3 Clamped). Old: before phase E's closed-gate fix the " +
      "windDown publish was material, so its Stored or Clamped ack attempted a poke (RRPoked, or RRPokeSkipped with " +
      "its reason). New: a closed gate never pokes (no attempt: neither event). FR-E is TRIGGER and never changes " +
      "tier. Not part of make warmstart-check's byte-identity set: the old side cannot be regenerated by make " +
      "warmstart on the current tree.",
    method:
      "Two runs of make warmstart (july-train, prepare_tape --no-schedule, test/integration/WarmStart.t.sol " +
      "WarmStartJulyTrain) with WARMSTART_GATE_OUT set, which also writes the closed-gate trace (every downgrade to " +
      "CLOSED, each windDown publish of it, its ack, and RRPoked or RRPokeSkipped for its epoch, from the captured " +
      "logs). Old: a scratch copy of the tree with src/reactive replaced by the old commit's (git archive <old> " +
      "src/reactive); new: the tree named below. Then npx tsx script/reproduce/closed_gate_pokes.ts --old <old trace> " +
      "--new <new trace> --old-src <old src/reactive> --new-src <new src/reactive> --old-commit <id> --new-commit " +
      "<id>, which refuses unless both runs hold the same downgrades and windDown epochs and the new code attempts no " +
      "poke on any of them.",
    tape: newT.tape,
    ticks: newT.ticks,
    old: {
      commit: a["old-commit"],
      tree: a["old-tree"] ?? `src/reactive as committed at ${a["old-commit"]}; every other file as in the new tree`,
      srcReactiveBlobs: blobIds(a["old-src"]!),
    },
    new: {
      commit: a["new-commit"],
      tree: a["new-tree"] ?? `the tree at ${a["new-commit"]}`,
      srcReactiveBlobs: blobIds(a["new-src"]!),
    },
    instances,
  };
  mkdirSync(dirname(out), { recursive: true });
  writeFileSync(out, JSON.stringify(record, null, 2) + "\n");
  console.log(`wrote ${out}`);
  for (const k of INSTANCES) {
    const r = instances[k] as { downgradesToClosed: number; totals: unknown };
    console.log(`${k}: ${r.downgradesToClosed} downgrades to CLOSED; ${JSON.stringify(r.totals)}`);
  }
  return 0;
}

if (process.argv[1] && import.meta.url === pathToFileURL(resolve(process.argv[1])).href) {
  process.exit(main(process.argv.slice(2)));
}
