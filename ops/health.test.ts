import { encodeFunctionData, parseAbi, toFunctionSelector, type Address, type Hex } from "viem";
import { describe, expect, it } from "vitest";

import {
  BASELINE_WEI_PER_MIN,
  DEFAULTS,
  ROLES,
  evaluate,
  innerSelector,
  parseWindow,
  rrCallAlerts,
  targetsOf,
  type FrWatch,
  type Sample,
  type TxLite,
} from "./health.ts";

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

describe("ops/health v1.2 baselines (spec-v1.2 9.3)", () => {
  it("pins FR-LAB at 0.099 lREACT per 80-s tick and FR-MAIN at 119 REACT a day", () => {
    expect(BASELINE_WEI_PER_MIN.frLab).toBe((99n * E * 60n) / 1000n / 80n); // 0.07425 a minute
    expect(BASELINE_WEI_PER_MIN.frMain).toBe((119n * E) / 1440n); // ≈ 0.0826 a minute
    expect(BASELINE_WEI_PER_MIN.frBase).toBe((33n * E * 60n) / 1000n / 80n);
    expect(BASELINE_WEI_PER_MIN.frE).toBe((32n * E * 60n) / 1000n / 80n);
    expect(ROLES.frMain.minBalanceWei).toBe(((119n * E) / 1440n) * 1440n); // one day of burn
    expect(DEFAULTS.fr).toBe(ROLES.frLab);
  });

  it("is quiet for FR-LAB at its tick burn plus a burst of Morpho events (5 min: 3.75 ticks + 20 events)", () => {
    const spent = (375n * 99n * E) / 100_000n + (20n * 17n * E) / 1000n; // ≈ 0.371 + 0.34 lREACT
    const prev: Sample = { t: 0, balance: 30n * E, debt: 0n };
    const cur: Sample = { t: 300, balance: 30n * E - spent, debt: 0n };
    expect(evaluate(prev, cur, ROLES.frLab)).toEqual([]);
  });

  it("flags FR-LAB burning five times its tick baseline", () => {
    const perMin = BASELINE_WEI_PER_MIN.frLab * 5n;
    const prev: Sample = { t: 0, balance: 30n * E, debt: 0n };
    const cur: Sample = { t: 300, balance: 30n * E - perMin * 5n, debt: 0n };
    expect(evaluate(prev, cur, ROLES.frLab).map((a) => a.kind)).toContain("BURN_SPIKE");
  });

  it("is quiet for FR-MAIN at 119 REACT a day with two days of balance", () => {
    const prev: Sample = { t: 0, balance: 250n * E, debt: 0n };
    const cur: Sample = { t: 300, balance: 250n * E - (119n * E * 300n) / 86_400n, debt: 0n };
    expect(evaluate(prev, cur, ROLES.frMain)).toEqual([]);
  });

  it("flags dust-event spam on FR-MAIN (3.5x its daily rate) and warns under one day of balance", () => {
    const prev: Sample = { t: 0, balance: 100n * E, debt: 0n };
    const cur: Sample = { t: 600, balance: 100n * E - (BASELINE_WEI_PER_MIN.frMain * 35n * 10n) / 10n, debt: 0n };
    const kinds = evaluate(prev, cur, ROLES.frMain).map((a) => a.kind);
    expect(kinds).toEqual(expect.arrayContaining(["BURN_SPIKE", "LOW_BALANCE", "LOW_RUNWAY"]));
  });
});

describe("ops/health targets", () => {
  it("reads FR-E, RR-E and FR-MAIN from the deployment files, skipping zero addresses", () => {
    const lab = {
      frLab: "0x00000000000000000000000000000000000000a1",
      frBase: "0x0000000000000000000000000000000000000000",
      frE: "0x00000000000000000000000000000000000000e1",
      rrAC: "0x00000000000000000000000000000000000000c1",
      rrE: "0x00000000000000000000000000000000000000e2",
      lock: "0x00000000000000000000000000000000000000ff",
      chainId: 5318007,
    };
    expect(targetsOf(lab).map((t) => [t.name, t.role])).toEqual([
      ["FR-LAB", "frLab"],
      ["FR-E", "frE"],
      ["RR-AC", "rr"],
      ["RR-E", "rr"],
    ]);
    expect(targetsOf({ frMain: "0x00000000000000000000000000000000000000f1" })).toEqual([
      { name: "FR-MAIN", address: "0x00000000000000000000000000000000000000f1", role: "frMain" },
    ]);
  });
});

describe("ops/health J17: calls that reach an owned RR inside a window", () => {
  const FR: Address = "0x00000000000000000000000000000000000000f1";
  const OWNER: Address = "0x791A79F22C9e78e94Ce79494929d36E0c4481497";
  const abi = parseAbi([
    "function rrCall(bytes data, uint256 value)",
    "function acceptRrOwnership()",
    "function setKind(uint8 kind, bool reset)",
    "function resume()",
  ]);
  const resumeData = encodeFunctionData({ abi, functionName: "resume" });
  const rrCall = encodeFunctionData({ abi, functionName: "rrCall", args: [resumeData, 0n] });
  const tx = (input: Hex, blockNumber: bigint, from: Address = OWNER, to: Address = FR): TxLite => ({
    hash: `0x${blockNumber.toString(16).padStart(64, "0")}`,
    from,
    to,
    input,
    blockNumber,
  });
  const watch = (w: Partial<FrWatch>) =>
    new Map<string, FrWatch>([[FR.toLowerCase(), { name: "FR-MAIN", owner: OWNER, ...w }]]);

  it("decodes rrCall's inner selector", () => {
    expect(innerSelector(rrCall)).toBe(toFunctionSelector("resume()"));
  });

  it("flags the owner's rrCall inside the window and names the inner call", () => {
    const a = rrCallAlerts([tx(rrCall, 120n)], watch({ fromBlock: 100n, toBlock: 200n }));
    expect(a).toHaveLength(1);
    expect(a[0].kind).toBe("RR_CALL");
    expect(a[0].detail).toContain("FR-MAIN: rrCall(resume())");
    expect(a[0].detail).toContain("the owner");
  });

  it("ignores calls outside the window, other functions, other contracts, and unlocked FRs", () => {
    const setKind = encodeFunctionData({ abi, functionName: "setKind", args: [0, true] });
    const other: Address = "0x00000000000000000000000000000000000000aa";
    expect(rrCallAlerts([tx(rrCall, 99n), tx(rrCall, 201n)], watch({ fromBlock: 100n, toBlock: 200n }))).toEqual([]);
    expect(rrCallAlerts([tx(setKind, 150n)], watch({ fromBlock: 100n }))).toEqual([]);
    expect(rrCallAlerts([tx(rrCall, 150n, OWNER, other)], watch({ fromBlock: 100n }))).toEqual([]);
    expect(rrCallAlerts([tx(rrCall, 150n)], watch({}))).toEqual([]); // not locked, no --window: setup, not a window
  });

  it("flags acceptRrOwnership in an open window, and a non-owner's attempt as one that reverts", () => {
    const accept = encodeFunctionData({ abi, functionName: "acceptRrOwnership" });
    const stranger: Address = "0x00000000000000000000000000000000000000bb";
    const a = rrCallAlerts([tx(accept, 500n), tx(rrCall, 501n, stranger)], watch({ fromBlock: 0n }));
    expect(a.map((x) => x.detail.split(" at ")[0])).toEqual(["FR-MAIN: acceptRrOwnership", "FR-MAIN: rrCall(resume())"]);
    expect(a[1].detail).toContain("not the owner");
  });

  it("parses --window", () => {
    expect(parseWindow("100:200")).toEqual({ fromBlock: 100n, toBlock: 200n });
    expect(parseWindow("100")).toEqual({ fromBlock: 100n, toBlock: undefined });
    expect(parseWindow(undefined)).toBeUndefined();
    expect(() => parseWindow("x")).toThrow();
  });
});
