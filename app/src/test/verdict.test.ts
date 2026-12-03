// MAIN-FORWARD's verdict date (lockConfig + seven days) and the funding runway beside it.

import { describe, expect, it } from "vitest";

import { DAY_SECONDS, formatAge, formatUtc, FR_MAIN_WEI_PER_DAY, runwayDays, verdictDate, verdictStatus } from "../lib/verdict.ts";

const lock = Date.UTC(2026, 11, 4, 10, 0, 0) / 1000; // 2026-12-04 10:00 UTC
const REACT = 10n ** 18n;

describe("verdict date", () => {
  it("is lockConfig's block time plus seven days", () => {
    expect(verdictDate(lock)!.toISOString()).toBe("2026-12-11T10:00:00.000Z");
    expect(formatUtc(verdictDate(lock)!)).toBe("2026-12-11 10:00 UTC");
  });

  it("does not exist before the lock", () => {
    expect(verdictDate(null)).toBeNull();
    expect(verdictDate(undefined)).toBeNull();
    expect(verdictDate(0)).toBeNull();
  });

  it("crosses month and year ends in UTC", () => {
    const late = Date.UTC(2026, 11, 28, 23, 30) / 1000;
    expect(verdictDate(late)!.toISOString()).toBe("2027-01-04T23:30:00.000Z");
  });
});

describe("verdict status", () => {
  it("says not deployed, then not locked, before it gives a date", () => {
    expect(verdictStatus({ deployed: false, locked: null, lockTs: null, nowTs: lock }).kind).toBe("not-deployed");
    expect(verdictStatus({ deployed: true, locked: false, lockTs: null, nowTs: lock }).kind).toBe("not-locked");
    // locked, but the lock's time is not known: no date is invented
    expect(verdictStatus({ deployed: true, locked: true, lockTs: null, nowTs: lock }).kind).toBe("not-locked");
  });

  it("is pending until the date, with the days left", () => {
    const st = verdictStatus({ deployed: true, locked: true, lockTs: lock, nowTs: lock + 2 * DAY_SECONDS });
    expect(st.kind).toBe("pending");
    if (st.kind === "pending") {
      expect(st.daysLeft).toBeCloseTo(5, 9);
      expect(st.runwayEnd).toBeNull();
      expect(st.fundedThrough).toBeNull();
    }
  });

  it("is reached on and after the date", () => {
    expect(verdictStatus({ deployed: true, locked: true, lockTs: lock, nowTs: lock + 7 * DAY_SECONDS }).kind).toBe("reached");
  });

  it("compares the runway at 119 REACT a day with the date", () => {
    const now = lock + DAY_SECONDS;
    const enough = verdictStatus({ deployed: true, locked: true, lockTs: lock, nowTs: now, balanceWei: 119n * 6n * REACT + REACT, debtWei: 0n });
    expect(enough.kind === "pending" && enough.fundedThrough).toBe(true);
    const short = verdictStatus({ deployed: true, locked: true, lockTs: lock, nowTs: now, balanceWei: 119n * 3n * REACT, debtWei: 0n });
    expect(short.kind === "pending" && short.fundedThrough).toBe(false);
    if (short.kind === "pending") expect(short.runwayEnd!.getTime() / 1000).toBe(now + 3 * DAY_SECONDS);
  });

  it("treats any debt as a stopped instance", () => {
    const st = verdictStatus({ deployed: true, locked: true, lockTs: lock, nowTs: lock, balanceWei: 10_000n * REACT, debtWei: 1n });
    expect(st.kind === "pending" && st.fundedThrough).toBe(false);
  });
});

describe("runway and ages", () => {
  it("divides the balance by the daily burn", () => {
    expect(runwayDays(FR_MAIN_WEI_PER_DAY * 7n)).toBe(7);
    expect(runwayDays(FR_MAIN_WEI_PER_DAY / 2n)).toBe(0.5);
    expect(runwayDays(0n)).toBe(0);
    expect(runwayDays(5n, 0n)).toBe(0);
  });

  it("formats ages in units a reader expects", () => {
    expect(formatAge(42)).toBe("42 s");
    expect(formatAge(600)).toBe("10 min");
    expect(formatAge(3 * 3600 + 300)).toBe("3 h 5 min");
    expect(formatAge(3 * DAY_SECONDS + 7200)).toBe("3 d 2 h");
    expect(formatAge(-1)).toBe("unknown");
  });
});
