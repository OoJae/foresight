// MAIN-FORWARD's first verdict date (PREREG C1: seven days of 24 h live after lockConfig; build plan O5) and the
// funding runway that decides whether the instance is still running on that date.

export const MAIN_FORWARD_DAYS = 7;
export const DAY_SECONDS = 86_400;
/** Spec 9.3's estimate for the ensemble instance on mainnet, wei per day (119 REACT). */
export const FR_MAIN_WEI_PER_DAY = 119n * 10n ** 18n;

/** lockConfig's block time plus seven days, or null while the configuration is not locked. */
export function verdictDate(lockTs: number | null | undefined): Date | null {
  if (lockTs === null || lockTs === undefined || !Number.isFinite(lockTs) || lockTs <= 0) return null;
  return new Date((lockTs + MAIN_FORWARD_DAYS * DAY_SECONDS) * 1000);
}

/** Days of operation a balance buys at a burn rate (0 when the rate is 0 or less). */
export function runwayDays(balanceWei: bigint, weiPerDay: bigint = FR_MAIN_WEI_PER_DAY): number {
  if (weiPerDay <= 0n || balanceWei <= 0n) return 0;
  // Two decimals of a day without losing precision on large balances.
  return Number((balanceWei * 100n) / weiPerDay) / 100;
}

export type VerdictStatus =
  | { kind: "not-deployed" }
  | { kind: "not-locked" }
  | { kind: "pending"; verdict: Date; daysLeft: number; runwayEnd: Date | null; fundedThrough: boolean | null }
  | { kind: "reached"; verdict: Date };

/**
 * Where MAIN-FORWARD stands. `runwayEnd` is now + balance / 119 REACT a day (spec 9.3's estimate); `fundedThrough` says
 * whether that reaches the verdict date (null when the balance is unknown). Debt stops reactions, so any debt makes
 * the runway end now.
 */
export function verdictStatus(args: {
  deployed: boolean;
  locked: boolean | null;
  lockTs: number | null;
  nowTs: number;
  balanceWei?: bigint | null;
  debtWei?: bigint | null;
  weiPerDay?: bigint;
}): VerdictStatus {
  if (!args.deployed) return { kind: "not-deployed" };
  const verdict = args.locked ? verdictDate(args.lockTs) : null;
  if (!verdict) return { kind: "not-locked" };
  const verdictTs = verdict.getTime() / 1000;
  if (args.nowTs >= verdictTs) return { kind: "reached", verdict };
  let runwayEnd: Date | null = null;
  let fundedThrough: boolean | null = null;
  if (args.balanceWei !== undefined && args.balanceWei !== null) {
    const days = args.debtWei && args.debtWei > 0n ? 0 : runwayDays(args.balanceWei, args.weiPerDay);
    runwayEnd = new Date((args.nowTs + days * DAY_SECONDS) * 1000);
    fundedThrough = runwayEnd.getTime() / 1000 >= verdictTs;
  }
  return { kind: "pending", verdict, daysLeft: (verdictTs - args.nowTs) / DAY_SECONDS, runwayEnd, fundedThrough };
}

/** "2026-12-11 10:00 UTC". */
export function formatUtc(d: Date): string {
  const iso = d.toISOString();
  return `${iso.slice(0, 10)} ${iso.slice(11, 16)} UTC`;
}

/** "3 min", "2 h 5 min", "4 d 3 h": an age or a duration in seconds. */
export function formatAge(seconds: number): string {
  if (!Number.isFinite(seconds) || seconds < 0) return "unknown";
  if (seconds < 90) return `${Math.round(seconds)} s`;
  const min = Math.round(seconds / 60);
  if (min < 90) return `${min} min`;
  const h = Math.floor(min / 60);
  if (h < 48) return `${h} h ${min % 60} min`;
  const d = Math.floor(h / 24);
  return `${d} d ${h % 24} h`;
}
