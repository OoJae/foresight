// Tier and reason codes (src/reactive/lib/FRStorage.sol FR.TIER_*, FR.R_*) and the window statistics the gate reads
// (spec v1.2 section 4; docs/gate.md). The plain sentence for each state is prose and lives in src/content/tiers.md.

export const TIER_NAMES = ["CLOSED", "CALIBRATED", "EARNED"] as const;
export const REASON_NAMES = [
  "OK",
  "INTEGRITY",
  "NO_EVIDENCE",
  "INFERIOR",
  "MISCALIBRATED",
  "EVIDENCE",
  "EVIDENCE_LOST",
] as const;
export const KIND_NAMES = ["MAIN_FORWARD", "TAPE", "DEMO", "TAPE_TEST"] as const;
export const MODE_NAMES = ["MODEL", "BASELINE", "TRIGGER"] as const;

export function tierName(tier: number): string {
  return TIER_NAMES[tier] ?? `tier ${tier}`;
}

export function reasonName(reason: number): string {
  return REASON_NAMES[reason] ?? `reason ${reason}`;
}

/**
 * The content section holding the plain sentence for a tier and reason: `closed-no_evidence`, `calibrated-ok`, ...
 * The caller falls back to `tier-<name>` and then `unknown` when a pair has no sentence of its own.
 */
export function sentenceKeys(tier: number, reason: number): string[] {
  const t = tierName(tier).toLowerCase();
  const r = reasonName(reason).toLowerCase();
  return [`${t}-${r}`, `tier-${t}`, "unknown"];
}

/**
 * The content section saying what a tier means for one instance (J6-6): FR-MAIN steers no vault and pokes nothing, so
 * its sentence is never the Mini's. `<instance>-<tier>-<reason>`, then `<instance>-tier-<tier>`, then `<instance>`.
 */
export function instanceSentenceKeys(instance: "main" | "mini", tier: number, reason: number): string[] {
  const t = tierName(tier).toLowerCase();
  const r = reasonName(reason).toLowerCase();
  return [`${instance}-${t}-${r}`, `${instance}-tier-${t}`, instance];
}

/** Window coverage with its N, as tier() and scores() report it: windowCovered / windowLabels. */
export function windowCoverage(windowCovered: number, windowLabels: number): { value: number | null; n: number } {
  return { value: windowLabels > 0 ? windowCovered / windowLabels : null, n: windowLabels };
}

/** tier().coverageQ24 as a fraction. */
export function q24ToNumber(q24: bigint | number): number {
  return Number(q24) / 2 ** 24;
}

/** ln(min E) from tier().eMinQ24, and E itself (spec 7.8: read eMin from tierView, never from the event). */
export function eMin(eMinQ24: bigint | number): { lnE: number; E: number } {
  const lnE = q24ToNumber(eMinQ24);
  return { lnE, E: Math.exp(lnE) };
}
