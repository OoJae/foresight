// Fixed-point helpers for the forecast lanes (spec v1.2 section 3.5, D43, D44), in BigInt so the page computes exactly
// what the chain computes.
//
// A committed lane is a uint16 Q15 value in [0, 65,535] (2^15 = utilization 1.0). It may exceed 1 (D43). What leaves
// the chain, and what the page shows as the published q90, is min(lane, 2^15) (Q.storeWad). predictNow returns lanes
// in WAD (lane * 1e18 / 2^15, exact), so they may exceed 1e18.

export const WAD = 10n ** 18n;
export const Q15_ONE = 32_768n;
export const Q15_MAX = 65_535n;
/** 1e18 / 2^15, exact. */
export const WAD_PER_Q15 = 30_517_578_125_000n;

/** Committed-word lane offsets (FRStorage FR.LANE_*). */
export const LANE = {
  CP2: 80n,
  CP3: 96n,
  ESN: 144n,
  PUB: 192n,
  CP1: 208n,
  LIN: 224n,
  /** theta_FRZ (int16 Q15) in Committed; q*_FRZ in Scored. */
  FRZ: 240n,
} as const;

/** A WAD lane value back to Q15 (exact for every value predictNow returns). */
export function q15FromWad(wad: bigint): bigint {
  return wad / WAD_PER_Q15;
}

/** min(lane, 2^15): the value the store receives and the chain scores (D43, D44). */
export function storeQ15(q15: bigint): bigint {
  return q15 > Q15_ONE ? Q15_ONE : q15 < 0n ? 0n : q15;
}

/** min(lane, 1e18) for a WAD lane: the published q90 (Q.storeWad). */
export function storeWad(wad: bigint): bigint {
  return wad > WAD ? WAD : wad < 0n ? 0n : wad;
}

/** The 16-bit lane at `shift` of a committed word. */
export function lane16(word: bigint, shift: bigint): bigint {
  return (word >> shift) & 0xffffn;
}

/** Arithmetic right shift rounding half to even (Q.rshift; BigInt >> floors, also for negatives). */
export function rshiftHalfEven(v: bigint, s: bigint): bigint {
  if (s === 0n) return v;
  let q = v >> s;
  const rem = v - (q << s);
  const half = 1n << (s - 1n);
  if (rem > half || (rem === half && (q & 1n) === 1n)) q += 1n;
  return q;
}

/** Unsigned n / d rounding half to even (Q.udivHE), d > 0. */
export function udivHE(n: bigint, d: bigint): bigint {
  if (d <= 0n) throw new RangeError("udivHE: d must be positive");
  let q = n / d;
  const r = n - q * d;
  const rest = d - r;
  if (r > rest || (r === rest && (q & 1n) === 1n)) q += 1n;
  return q;
}

/** Q.q15Wide: a Q24 value to a Q15 lane in [0, 65,535]. */
export function q15Wide(qQ24: bigint): bigint {
  if (qQ24 <= 0n) return 0n;
  const v = rshiftHalfEven(qQ24, 9n);
  return v > Q15_MAX ? Q15_MAX : v;
}

/**
 * The ensemble mix of spec section 3.5 over the first `n` experts, in the order [CP1, CP2, CP3, ESN, LIN]:
 * q15Wide(udivHE((sum m_i q_i) << 9, sum m_i) + theta_ENS). n = 5 is the published ENS; n = 3 is mix without the
 * network (and without LIN), the quantity the network's marginal effect is measured against (spec 7.8). Returns null
 * when the weights over the first n experts are all zero (the chain never mixes such a cache for n = 5; for n = 3 the
 * spec leaves it undefined).
 */
export function mixQ15(m: readonly bigint[], q: readonly bigint[], n: number, thetaEnsQ24: bigint): bigint | null {
  let num = 0n;
  let den = 0n;
  for (let k = 0; k < n; k++) {
    num += m[k] * q[k];
    den += m[k];
  }
  if (den === 0n) return null;
  return q15Wide(udivHE(num << 9n, den) + thetaEnsQ24);
}

export interface MarginalEffect {
  /** min(ENS, 1) - min(mix without the network, 1), in bp of utilization (signed; spec 7.8, D38). */
  bp: number | null;
  /** ENS recomputed from the views equals predictNow's ENS (a consistency check of the read). */
  ensMatches: boolean;
  ensQ15: bigint;
  minusNetQ15: bigint | null;
}

/**
 * The network's marginal effect from one market's views: predictNow (WAD lanes ENS, CP1, CP2, CP3, ESN, LIN) and
 * slotState's cached mix weights (Q15, [CP1, CP2, CP3, ESN, LIN]) and theta_ENS (thetaQ24[6]).
 */
export function marginalEffect(
  predict: { ens: bigint; cp1: bigint; cp2: bigint; cp3: bigint; esn: bigint; lin: bigint },
  mix: readonly (number | bigint)[],
  thetaEnsQ24: number | bigint,
): MarginalEffect {
  const m = mix.map((x) => BigInt(x));
  const q = [predict.cp1, predict.cp2, predict.cp3, predict.esn, predict.lin].map(q15FromWad);
  const theta = BigInt(thetaEnsQ24);
  const ensQ15 = q15FromWad(predict.ens);
  const all = m.every((x) => x === 0n) ? [1n, 1n, 1n, 1n, 1n] : m; // an all-zero cache reads as uniform (spec 3.5)
  const ensViews = mixQ15(all, q, 5, theta);
  const minusNetQ15 = mixQ15(m, q, 3, theta);
  const bp =
    minusNetQ15 === null ? null : (Number(storeQ15(ensQ15) - storeQ15(minusNetQ15)) * 10_000) / Number(Q15_ONE);
  return { bp, ensMatches: ensViews === ensQ15, ensQ15, minusNetQ15 };
}

export interface LaneDisplay {
  /** min(lane, 1) as a fraction: what is published. */
  published: number;
  /** The lane itself as a fraction (may exceed 1). */
  raw: number;
  /** The lane is above 1 and the published value is cut to 1. */
  capped: boolean;
}

/** How a WAD lane is shown: the published min(lane, 1), with the raw lane kept for the detail line. */
export function laneDisplay(wad: bigint): LaneDisplay {
  const pub = storeWad(wad);
  return { published: Number(pub) / 1e18, raw: Number(wad) / 1e18, capped: wad > WAD };
}

/** The six forecast lanes of a Committed word (ring word 2), Q15, and the published value. */
export function committedLanes(word: bigint): {
  pub: bigint;
  cp1: bigint;
  cp2: bigint;
  cp3: bigint;
  esn: bigint;
  lin: bigint;
  published: bigint;
} {
  const pub = lane16(word, LANE.PUB);
  return {
    pub,
    cp1: lane16(word, LANE.CP1),
    cp2: lane16(word, LANE.CP2),
    cp3: lane16(word, LANE.CP3),
    esn: lane16(word, LANE.ESN),
    lin: lane16(word, LANE.LIN),
    published: storeQ15(pub),
  };
}

/** One market's last published q90 as a fraction of 1. `pub().lastQ90` packs four uint64 WAD values, slot m at bits
 * [64m, 64m + 64) (FRStorage.lastQ90); reading the whole word as one number gives nonsense (about 2^128 when slot 2
 * holds 1e18). */
export function lastPublishedQ90(packed: bigint, slot: number): number {
  return Number((packed >> BigInt(64 * slot)) & 0xffff_ffff_ffff_ffffn) / 1e18;
}
