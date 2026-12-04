// The loop tally (ops/loops.ts `tally`), S0.2's verdict (ops/loops.ts `s02Verdict`) and the sentences built from them.
// No RPC code here, so the home page can use it without loading the chain client.

import { fill, section } from "./content.ts";
import type { SiteData } from "./site-data.ts";

export interface TallyInput {
  skip?: unknown;
  poke?: unknown;
  processed?: unknown;
  ack?: unknown;
  pass: boolean;
}

/** ops/loops.ts `tally`, unchanged. */
export function tally(loops: TallyInput[]) {
  const skipped = loops.filter((l) => l.skip).length;
  const poked = loops.filter((l) => l.poke).length;
  const passed = loops.filter((l) => l.pass).length;
  const failed = loops.filter((l) => l.processed && l.ack && !l.pass).length;
  return { pings: loops.length, skipped, poked, passed, failed, open: poked - passed - failed };
}

/** ops/loops.ts PASS_MARK (build plan O1): poked loops that must close with a passing status, none failed. */
export const PASS_MARK = 10;

/** S0.2's verdict: "pass", "not-yet" or "failed". */
export type S02Verdict = "pass" | "not-yet" | "failed";

/**
 * ops/loops.ts `s02Verdict` as a state: failed once any loop failed; pass once `mark` poked loops passed with none
 * failed or still open; otherwise not yet.
 */
export function s02Verdict(loops: TallyInput[], mark: number = PASS_MARK): S02Verdict {
  const t = tally(loops);
  if (t.failed > 0) return "failed";
  if (t.passed >= mark && t.open === 0) return "pass";
  return "not-yet";
}

/** Placeholders for src/content/live.md `s02-tally` and `s02-verdict-*`. */
export function tallyVars(loops: TallyInput[], mark: number = PASS_MARK): Record<string, number> {
  const t = tally(loops);
  return { passed: t.passed, poked: t.poked, skipped: t.skipped, open: t.open, failed: t.failed, pings: t.pings, mark };
}

/** The pass mark of the committed snapshot: the file's own, or ops/loops.ts's when an older file lacks it. */
export function snapshotMark(data: SiteData): number {
  return data.s02Snapshot?.passMark ?? PASS_MARK;
}

/** Rendered HTML back to plain text: tags dropped and the renderer's entities decoded (fill() escapes it again). */
function plain(html: string): string {
  return html
    .replace(/<[^>]+>/g, "")
    .replace(/&#39;|&#x27;/g, "'")
    .replace(/&quot;/g, '"')
    .replace(/&lt;/g, "<")
    .replace(/&gt;/g, ">")
    .replace(/&amp;/g, "&")
    .replace(/\s+/g, " ")
    .trim();
}

/** The home page's one-line S0.2 count, from the committed snapshot (empty without one). */
export function s02TallyText(data: SiteData): string {
  if (!data.s02Snapshot) return "";
  const html = section(data, "live", "s02-tally");
  if (!html) return "";
  return plain(fill(html, tallyVars(data.s02Snapshot.loops, snapshotMark(data))));
}

/** The home page's S0.2 verdict sentence, from the committed snapshot (empty without one). */
export function s02VerdictText(data: SiteData): string {
  if (!data.s02Snapshot) return "";
  const mark = snapshotMark(data);
  const html = section(data, "live", `s02-verdict-${s02Verdict(data.s02Snapshot.loops, mark)}`);
  if (!html) return "";
  return plain(fill(html, tallyVars(data.s02Snapshot.loops, mark)));
}
