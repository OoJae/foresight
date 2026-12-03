import {
  createPublicClient,
  custom,
  encodeAbiParameters,
  encodeEventTopics,
  encodeFunctionData,
  numberToHex,
  parseAbi,
  parseAbiItem,
  parseAbiParameters,
  toFunctionSelector,
  type Address,
  type Hex,
  type PublicClient,
} from "viem";
import { describe, expect, it } from "vitest";

import {
  BASELINE_WEI_PER_MIN,
  DEFAULTS,
  MINI_ROLES,
  ROLES,
  evaluate,
  innerSelector,
  lockBlockIn,
  parseWindow,
  profileOf,
  rolesFor,
  rrCallAlerts,
  scanGapAlerts,
  scanRange,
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

describe("ops/health profiles: the Mini's funding (deploy/mini.json)", () => {
  it("picks the profile from --profile or the deployment file's name", () => {
    expect(profileOf("reports/deployments/mini-lasna.json")).toBe("mini");
    expect(profileOf("reports/tmp/mini-rehearsal/mini-lasna.json")).toBe("mini");
    expect(profileOf("reports/deployments/mainnet-reactive.json")).toBe("main");
    expect(profileOf("reports/deployments/lab-lasna.json")).toBe("lab");
    expect(profileOf("reports/deployments/lab-lasna.json", "mini")).toBe("mini");
    expect(() => profileOf("x.json", "demo")).toThrow();
    expect(rolesFor("mini")).toBe(MINI_ROLES);
    expect(rolesFor("lab")).toBe(ROLES);
    expect(rolesFor("main")).toBe(ROLES);
  });

  it("is quiet for a Mini RR at 2 lREACT after a few reactions, where the lab's 2 lREACT floor would fire", () => {
    // RR-A or RR-B funded with 2 lREACT; 10 reactions at 0.011 in 5 minutes (a burst of vault flows and acks).
    const prev: Sample = { t: 0, balance: 2n * E, debt: 0n };
    const cur: Sample = { t: 300, balance: 2n * E - (110n * E) / 1000n, debt: 0n };
    expect(evaluate(prev, cur, MINI_ROLES.rr)).toEqual([]);
    expect(evaluate(prev, cur, ROLES.rr).map((a) => a.kind)).toContain("LOW_BALANCE");
  });

  it("flags a Mini RR near debt (below 0.5 lREACT) and the same Withdraw spam as the lab", () => {
    const low: Sample = { t: 0, balance: (4n * E) / 10n, debt: 0n };
    expect(evaluate(undefined, low, MINI_ROLES.rr).map((a) => a.kind)).toEqual(["LOW_BALANCE"]);
    const spent = (111n * E * 450n) / 10_000n / 3n; // 150 zero-asset Withdraw events in 5 minutes
    const kinds = evaluate({ t: 0, balance: 2n * E, debt: 0n }, { t: 300, balance: 2n * E - spent, debt: 0n }, MINI_ROLES.rr)
      .map((a) => a.kind);
    expect(kinds).toContain("BURN_SPIKE");
  });

  it("is quiet for the Mini's FR-LAB at 1.8x its tick burn with 20 lREACT left, and warns under an hour of baseline", () => {
    const perMin = (BASELINE_WEI_PER_MIN.frLab * 18n) / 10n;
    const prev: Sample = { t: 0, balance: 20n * E, debt: 0n };
    expect(evaluate(prev, { t: 300, balance: 20n * E - perMin * 5n, debt: 0n }, MINI_ROLES.frLab)).toEqual([]);
    const low: Sample = { t: 0, balance: BASELINE_WEI_PER_MIN.frLab * 59n, debt: 0n };
    expect(evaluate(undefined, low, MINI_ROLES.frLab).map((a) => a.kind)).toEqual(["LOW_BALANCE"]);
    expect(MINI_ROLES.frLab.maxBurnWeiPerMin).toBe(ROLES.frLab.maxBurnWeiPerMin);
    expect(MINI_ROLES.frMain).toBe(ROLES.frMain);
  });
});

describe("ops/health J17 coverage: no block skipped between runs", () => {
  const FR = "0x00000000000000000000000000000000000000f1";
  const OWNER = "0x791A79F22C9e78e94Ce79494929d36E0c4481497" as const;
  const watch = (w: Partial<FrWatch>) =>
    new Map<string, FrWatch>([[FR, { name: "FR-MAIN", owner: OWNER, ...w }]]);

  it("scans oldest first from the block after the last one, catching up at most --max-blocks a run", () => {
    expect(scanRange(undefined, 10_000n, 100n, 2_000n)).toEqual({ from: 9_900n, to: 10_000n });
    expect(scanRange(9_950n, 10_000n, 100n, 2_000n)).toEqual({ from: 9_951n, to: 10_000n });
    // Five hours paused: the next runs continue from block 5,001 instead of jumping to the head.
    expect(scanRange(5_000n, 10_000n, 100n, 2_000n)).toEqual({ from: 5_001n, to: 7_000n });
    expect(scanRange(7_000n, 10_000n, 100n, 2_000n)).toEqual({ from: 7_001n, to: 9_000n });
    expect(scanRange(10_000n, 10_000n, 100n, 2_000n)).toEqual({ from: 10_001n, to: 10_000n }); // nothing new
  });

  it("starts at --window's start on a first run and stops at its end", () => {
    expect(scanRange(undefined, 10_000n, 100n, 2_000n, { fromBlock: 4_000n })).toEqual({ from: 4_000n, to: 5_999n });
    expect(scanRange(undefined, 10_000n, 100n, 2_000n, { fromBlock: 4_000n, toBlock: 4_500n })).toEqual({
      from: 4_000n,
      to: 4_500n,
    });
    expect(scanRange(1_000n, 10_000n, 100n, 2_000n, { fromBlock: 4_000n })).toEqual({ from: 4_000n, to: 5_999n });
  });

  it("flags a first run that starts after the lock (window blocks before the scan), and nothing once covered", () => {
    // Lock older than the first scan: fromBlock 0 = "before the scan".
    const gap = scanGapAlerts(undefined, 9_900n, watch({ fromBlock: 0n }));
    expect(gap).toHaveLength(1);
    expect(gap[0].kind).toBe("SCAN_GAP");
    expect(gap[0].detail).toContain("FR-MAIN: blocks before block 9900");
    // The lock fell inside this scan, or --window starts the scan at the lock: no gap.
    expect(scanGapAlerts(undefined, 9_900n, watch({ fromBlock: 9_950n }), new Set([FR]))).toEqual([]);
    expect(scanGapAlerts(undefined, 4_000n, watch({ fromBlock: 4_000n }))).toEqual([]);
    // Later runs continue from the last scanned block: no gap.
    expect(scanGapAlerts(9_999n, 10_000n, watch({ fromBlock: 0n }))).toEqual([]);
    // Unlocked FRs (no window) are not watched.
    expect(scanGapAlerts(undefined, 9_900n, watch({}))).toEqual([]);
  });

  it("names the skipped span when a window starts before the scan", () => {
    const gap = scanGapAlerts(undefined, 9_900n, watch({ fromBlock: 9_000n, toBlock: 9_500n }));
    expect(gap.map((a) => a.detail.split(" of its")[0])).toEqual(["FR-MAIN: blocks 9000-9500"]);
  });
});

describe("ops/health ConfigLocked lookup in spans (Lasna refuses more than 30,000 blocks per eth_getLogs)", () => {
  const FR: Address = "0x00000000000000000000000000000000000000f1";
  const LOCKED = parseAbiItem("event ConfigLocked(bytes32 tierParamsHash, bytes32 modelParamsHash, bytes32 stateHash)");

  /** A scripted node that refuses ranges over `maxRange` (-32012, as Lasna) and holds one ConfigLocked at `lockAt`. */
  function node(maxRange: bigint, lockAt?: bigint) {
    const ranges: [bigint, bigint][] = [];
    const pc = createPublicClient({
      transport: custom(
        {
          async request({ method, params }) {
            if (method !== "eth_getLogs") throw new Error(`scripted node: ${method} not scripted`);
            const [f] = params as [{ fromBlock: Hex; toBlock: Hex }];
            const lo = BigInt(f.fromBlock);
            const hi = BigInt(f.toBlock);
            ranges.push([lo, hi]);
            if (hi - lo + 1n > maxRange) {
              throw Object.assign(new Error("getLogs request exceeded max allowed range"), { code: -32012 });
            }
            if (lockAt === undefined || lockAt < lo || lockAt > hi) return [];
            return [
              {
                address: FR,
                topics: encodeEventTopics({ abi: [LOCKED], eventName: "ConfigLocked" }),
                data: encodeAbiParameters(parseAbiParameters("bytes32, bytes32, bytes32"), [
                  `0x${"11".repeat(32)}`,
                  `0x${"22".repeat(32)}`,
                  `0x${"33".repeat(32)}`,
                ]),
                blockNumber: numberToHex(lockAt),
                transactionHash: `0x${"aa".repeat(32)}`,
                transactionIndex: "0x0",
                blockHash: `0x${"bb".repeat(32)}`,
                logIndex: "0x0",
                removed: false,
              },
            ];
          },
        },
        { retryCount: 0 },
      ),
    }) as PublicClient;
    return { pc, ranges };
  }

  it("finds a lock past the first 30,000 blocks of a large scan without an oversized range", async () => {
    const n = node(30_000n, 9_870_123n);
    expect(await lockBlockIn(n.pc, FR, 9_808_828n, 9_878_827n)).toBe(9_870_123n);
    expect(n.ranges).toEqual([
      [9_808_828n, 9_838_827n],
      [9_838_828n, 9_868_827n],
      [9_868_828n, 9_878_827n],
    ]);
    // The pre-fix call, one range over the whole scan, is refused.
    await expect(
      n.pc.getLogs({ address: FR, event: LOCKED, fromBlock: 9_808_828n, toBlock: 9_878_827n }),
    ).rejects.toThrow(/max allowed range/);
  });

  it("reads one span for a normal run and returns undefined when the lock is older than the scan", async () => {
    const n = node(30_000n);
    expect(await lockBlockIn(n.pc, FR, 1_000n, 2_999n)).toBeUndefined();
    expect(n.ranges).toEqual([[1_000n, 2_999n]]);
  });

  it("honours a smaller --log-range and halves a span a stricter node refuses", async () => {
    const n = node(5_000n, 12_345n);
    expect(await lockBlockIn(n.pc, FR, 0n, 19_999n, 10_000n)).toBe(12_345n);
    expect(n.ranges.filter(([lo, hi]) => hi - lo + 1n > 5_000n)).toEqual([
      [0n, 9_999n],
      [10_000n, 19_999n],
    ]);
  });
});
