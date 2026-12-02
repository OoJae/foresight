import { describe, expect, it } from "vitest";

import { DEFAULTS, evaluate, type Sample } from "./health.ts";

const E = 10n ** 18n;

describe("ops/health evaluate", () => {
  it("is quiet for a funded RR at its normal burn (about 1 lREACT per 75 minutes)", () => {
    const prev: Sample = { t: 0, balance: 15n * E, debt: 0n };
    const cur: Sample = { t: 300, balance: 15n * E - (E * 5n) / 75n, debt: 0n };
    expect(evaluate(prev, cur, DEFAULTS.rr)).toEqual([]);
  });

  it("flags the zero-asset Withdraw spam of the review PoC (0.0111 lREACT per event) as a burn spike", () => {
    // 450 spam events in 5 minutes drain 5 lREACT: the RR would be in debt within the hour.
    const spent = (111n * E * 450n) / 10_000n;
    const prev: Sample = { t: 0, balance: 15n * E, debt: 0n };
    const cur: Sample = { t: 300, balance: 15n * E - spent, debt: 0n };
    const kinds = evaluate(prev, cur, DEFAULTS.rr).map((a) => a.kind);
    expect(kinds).toContain("BURN_SPIKE");
    expect(kinds).toContain("LOW_RUNWAY");
  });

  it("counts new debt as spend and always flags debt", () => {
    const prev: Sample = { t: 0, balance: 0n, debt: 0n };
    const cur: Sample = { t: 60, balance: 0n, debt: E };
    const kinds = evaluate(prev, cur, DEFAULTS.rr).map((a) => a.kind);
    expect(kinds).toEqual(expect.arrayContaining(["DEBT", "LOW_BALANCE", "BURN_SPIKE"]));
  });

  it("reads a top-up as no burn", () => {
    const prev: Sample = { t: 0, balance: 3n * E, debt: 0n };
    const cur: Sample = { t: 300, balance: 20n * E, debt: 0n };
    expect(evaluate(prev, cur, DEFAULTS.rr)).toEqual([]);
  });

  it("has no burn alerts on the first sample", () => {
    expect(evaluate(undefined, { t: 0, balance: 15n * E, debt: 0n }, DEFAULTS.rr)).toEqual([]);
  });
});
