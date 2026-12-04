// The lane display (min(lane, 1); spec D43, D44) and the chain's fixed-point rounding, mirrored in BigInt.

import { describe, expect, it } from "vitest";

import {
  committedLanes,
  LANE,
  laneDisplay,
  lastPublishedQ90,
  marginalEffect,
  mixQ15,
  q15FromWad,
  q15Wide,
  Q15_MAX,
  Q15_ONE,
  rshiftHalfEven,
  storeQ15,
  storeWad,
  udivHE,
  WAD,
  WAD_PER_Q15,
} from "../lib/lanes.ts";

const wad = (q15: bigint) => q15 * WAD_PER_Q15;

describe("the published value is min(lane, 1)", () => {
  it("cuts a lane above one to exactly one, and leaves a lane at or below one alone", () => {
    expect(storeQ15(40_000n)).toBe(Q15_ONE);
    expect(storeQ15(Q15_ONE)).toBe(Q15_ONE);
    expect(storeQ15(12_345n)).toBe(12_345n);
    expect(storeWad(wad(Q15_MAX))).toBe(WAD);
    expect(storeWad(WAD - 1n)).toBe(WAD - 1n);
    expect(storeWad(wad(Q15_ONE))).toBe(WAD);
  });

  it("shows the published value and keeps the raw lane for the detail line", () => {
    const above = laneDisplay(wad(49_152n)); // 1.5
    expect(above).toEqual({ published: 1, raw: 1.5, capped: true });
    const below = laneDisplay(wad(16_384n)); // 0.5
    expect(below).toEqual({ published: 0.5, raw: 0.5, capped: false });
    expect(laneDisplay(WAD).capped).toBe(false);
  });

  it("predictNow's WAD lanes convert back to Q15 exactly", () => {
    for (const q of [0n, 1n, 32_767n, 32_768n, 65_535n]) expect(q15FromWad(wad(q))).toBe(q);
    expect(WAD_PER_Q15 * Q15_ONE).toBe(WAD);
  });

  it("reads the six forecast lanes of a Committed word at the FR.LANE_* offsets", () => {
    const word =
      (40_000n << LANE.PUB) | (30_000n << LANE.CP1) | (31_000n << LANE.CP2) | (32_000n << LANE.CP3) | (50_000n << LANE.ESN) | (29_000n << LANE.LIN);
    const l = committedLanes(word);
    expect(l).toEqual({ pub: 40_000n, cp1: 30_000n, cp2: 31_000n, cp3: 32_000n, esn: 50_000n, lin: 29_000n, published: Q15_ONE });
  });
});

describe("Q.sol rounding", () => {
  it("rshiftHalfEven rounds half to even, also for negative values", () => {
    expect(rshiftHalfEven(3n, 1n)).toBe(2n); // 1.5 -> 2
    expect(rshiftHalfEven(5n, 1n)).toBe(2n); // 2.5 -> 2
    expect(rshiftHalfEven(7n, 1n)).toBe(4n); // 3.5 -> 4
    expect(rshiftHalfEven(-3n, 1n)).toBe(-2n); // -1.5 -> -2
    expect(rshiftHalfEven(-5n, 1n)).toBe(-2n); // -2.5 -> -2
    expect(rshiftHalfEven(1023n, 9n)).toBe(2n);
    expect(rshiftHalfEven(9n, 0n)).toBe(9n);
  });

  it("udivHE rounds half to even", () => {
    expect(udivHE(5n, 2n)).toBe(2n);
    expect(udivHE(7n, 2n)).toBe(4n);
    expect(udivHE(10n, 4n)).toBe(2n);
    expect(udivHE(11n, 4n)).toBe(3n);
    expect(() => udivHE(1n, 0n)).toThrow();
  });

  it("q15Wide floors at 0 and caps at 65,535", () => {
    expect(q15Wide(-1n)).toBe(0n);
    expect(q15Wide(0n)).toBe(0n);
    expect(q15Wide(1n << 24n)).toBe(Q15_ONE); // 1.0 in Q24
    expect(q15Wide(3n << 24n)).toBe(Q15_MAX); // 3.0 is above the lane range
  });
});

describe("the network's marginal effect from the views (spec 7.8)", () => {
  const uniform = [32_768, 32_768, 32_768, 32_768, 32_768];

  it("recomputes ENS from slotState's cache exactly and measures it against the mix without ESN and LIN", () => {
    const q = { cp1: 20_000n, cp2: 21_000n, cp3: 22_000n, esn: 24_000n, lin: 23_000n };
    const theta = 0n;
    const ens = mixQ15(uniform.map(BigInt), [q.cp1, q.cp2, q.cp3, q.esn, q.lin], 5, theta)!;
    expect(ens).toBe(22_000n); // the mean of the five
    const e = marginalEffect(
      { ens: wad(ens), cp1: wad(q.cp1), cp2: wad(q.cp2), cp3: wad(q.cp3), esn: wad(q.esn), lin: wad(q.lin) },
      uniform,
      theta,
    );
    expect(e.ensMatches).toBe(true);
    expect(e.minusNetQ15).toBe(21_000n); // the mean of the three rules
    expect(e.bp).toBeCloseTo((1_000 / 32_768) * 10_000, 9); // +305.2 bp, signed
  });

  it("keeps the sign: a network that pulls the forecast down gives a negative effect", () => {
    const q = { cp1: 20_000n, cp2: 20_000n, cp3: 20_000n, esn: 10_000n, lin: 20_000n };
    const ens = mixQ15(uniform.map(BigInt), [q.cp1, q.cp2, q.cp3, q.esn, q.lin], 5, 0n)!;
    const e = marginalEffect({ ens: wad(ens), ...Object.fromEntries(Object.entries(q).map(([k, v]) => [k, wad(v)])) } as never, uniform, 0);
    expect(e.bp).toBeLessThan(0);
  });

  it("measures both sides as the store receives them: above one the effect is zero", () => {
    const q = { cp1: 40_000n, cp2: 40_000n, cp3: 40_000n, esn: 60_000n, lin: 40_000n };
    const ens = mixQ15(uniform.map(BigInt), [q.cp1, q.cp2, q.cp3, q.esn, q.lin], 5, 0n)!;
    expect(ens).toBeGreaterThan(Q15_ONE);
    const e = marginalEffect({ ens: wad(ens), cp1: wad(q.cp1), cp2: wad(q.cp2), cp3: wad(q.cp3), esn: wad(q.esn), lin: wad(q.lin) }, uniform, 0);
    expect(e.bp).toBe(0);
  });

  it("applies theta_ENS in Q24 before the Q15 rounding", () => {
    const m = uniform.map(BigInt);
    const base = mixQ15(m, [20_000n, 20_000n, 20_000n, 20_000n, 20_000n], 5, 0n)!;
    const shifted = mixQ15(m, [20_000n, 20_000n, 20_000n, 20_000n, 20_000n], 5, 1n << 21n)!; // +1/8
    expect(shifted - base).toBe(4_096n);
  });

  it("flags a read where predictNow's ENS does not match the views", () => {
    const e = marginalEffect({ ens: wad(30_000n), cp1: wad(1n), cp2: wad(1n), cp3: wad(1n), esn: wad(1n), lin: wad(1n) }, uniform, 0);
    expect(e.ensMatches).toBe(false);
  });

  it("is undefined (null) when the three rules' cached weights are all zero", () => {
    const e = marginalEffect({ ens: wad(1n), cp1: wad(1n), cp2: wad(1n), cp3: wad(1n), esn: wad(1n), lin: wad(1n) }, [0, 0, 0, 32_768, 32_768], 0);
    expect(e.bp).toBeNull();
  });

  it("reads an all-zero cache as uniform for ENS (spec 3.5)", () => {
    const e = marginalEffect({ ens: wad(5n), cp1: wad(5n), cp2: wad(5n), cp3: wad(5n), esn: wad(5n), lin: wad(5n) }, [0, 0, 0, 0, 0], 0);
    expect(e.ensMatches).toBe(true);
  });
});

describe("pub().lastQ90 packs one uint64 WAD per slot (FRStorage.lastQ90)", () => {
  it("unpacks each slot; the whole word is never read as one number", () => {
    const packed = (WAD << 128n) | (920_000_000_000_000_000n << 64n) | 874_100_000_000_000_000n;
    expect(lastPublishedQ90(packed, 0)).toBeCloseTo(0.8741, 12);
    expect(lastPublishedQ90(packed, 1)).toBeCloseTo(0.92, 12);
    expect(lastPublishedQ90(packed, 2)).toBe(1);
    expect(lastPublishedQ90(packed, 3)).toBe(0);
    expect(Number(packed) / 1e18).toBeGreaterThan(1e38); // what the page showed before: 3.4e+40%
  });
});

