// A SYNTHETIC hero series for tests only: a smooth made-up curve, not KelpDAO data and not a result. The site never
// imports this file; it draws only reports/demo/demo.json.

import type { HeroSeries } from "../lib/site-data.ts";

export function syntheticHero(): HeroSeries {
  const t0 = 1_800_000_000;
  const n = 24;
  const t = Array.from({ length: n }, (_, i) => t0 + i * 80);
  const uPeak = t.map((_, i) => Math.min(1, 0.5 + i * 0.02));
  const q90 = t.map((_, i) => Math.min(1, 0.55 + i * 0.02));
  return {
    label: "SYNTHETIC TEST SERIES (not a replay, not a result)",
    venue: "Foundry",
    market: "test market",
    t,
    uPeak,
    q90,
    netBp: t.map((_, i) => (i === 3 ? null : i - 12)),
    ensMinusRuleBp: t.map((_, i) => (i % 5) - 2),
    gate: [[t[4], t[10]]],
    runs: [
      { t: t[6], by: "team" },
      { t: t[12], by: "foresight" },
    ],
    withdrawals: [
      { t: t[2], eth: 10 },
      { t: t[8], eth: 40 },
    ],
    markers: [{ t: t[15], label: "test marker" }],
  };
}
