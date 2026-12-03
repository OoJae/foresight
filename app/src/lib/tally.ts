// The loop tally (ops/loops.ts `tally`) and the sentence built from it. No RPC code here, so the home page can use it
// without loading the chain client.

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

/** Placeholders for src/content/live.md `s02-tally`. */
export function tallyVars(loops: TallyInput[]): Record<string, number> {
  const t = tally(loops);
  return { passed: t.passed, poked: t.poked, skipped: t.skipped, open: t.open, failed: t.failed, pings: t.pings };
}

/** The home page's one-line S0.2 count, from the committed snapshot (empty without one). */
export function s02TallyText(data: SiteData): string {
  if (!data.s02Snapshot) return "";
  const html = section(data, "live", "s02-tally");
  if (!html) return "";
  return fill(html, tallyVars(data.s02Snapshot.loops))
    .replace(/<[^>]+>/g, "")
    .replace(/\s+/g, " ")
    .trim();
}
