// FR-level twin, the integer kernels (spec-v1.2 10): src/reactive/lib/Q.sol and the pure kernels of
// src/reactive/lib/ForesightScore.sol (loss, ACI, the Hedge, the mix, the e-process step, window statistics), as the
// code stands with D44 (612bb0c plus the D44 core). Every function returns exactly what the Solidity returns, bit for
// bit, for every input the Solidity accepts; words are uint256 held as non-negative BigInt, signed lanes are
// sign-extended on read and written back in two's complement. The brain kernels are twin/brain.ts (bit-exact with the
// generated ForesightBrain).
//
// D44 (spec-v1.2 2; orchestrator decision 2026-12-03, POST HOC) is on by default (`D44_ON`): `scoreCap` reads every
// lane the chain scores as min(lane, 2^15) (the seven losses, hence the block sums, the gate ratio and the Hedge
// losses, and the e-process denominator; the ACI miss tests are unchanged in effect), and `frzWide` puts q*_FRZ at
// maturity on the wide grid (ForesightTick._mature). `D43` (both off) is the code as committed at 612bb0c, kept so the
// twin still reproduces that commit's warm start.

export const M256 = (1n << 256n) - 1n;
export const Q24 = 1n << 24n;
export const Q15 = 1n << 15n;
export const WAD = 10n ** 18n;
/** 1e18 / 2^15, exact. */
export const WAD_PER_Q15 = 30_517_578_125_000n;
export const MAX104 = (1n << 104n) - 1n;
export const U32_MAX = (1n << 32n) - 1n;

/** D44 switches (both on = the code since D44, the default; both off = D43 as committed at 612bb0c). */
export interface D44 {
  /** Score min(lane, 2^15): labelV12's seven losses, the block sums, the gate ratio, the Hedge, the e-process den. */
  scoreCap: boolean;
  /** q*_FRZ at maturity on the wide grid (Q.q15Wide) instead of Q.q15Clamped. */
  frzWide: boolean;
}
export const D43: D44 = { scoreCap: false, frzWide: false };
export const D44_ON: D44 = { scoreCap: true, frzWide: true };
/** The twin's default semantics: the chain's since D44. */
export const D44_DEFAULT: D44 = D44_ON;

/* ------------------------------------------------------------------------------------------------ words and lanes */

export const u256 = (v: bigint): bigint => BigInt.asUintN(256, v);
export const i256 = (v: bigint): bigint => BigInt.asIntN(256, v);

/** Signed `bits`-wide lane at bit offset `o`. */
export const sx = (w: bigint, o: number, bits: number): bigint => BigInt.asIntN(bits, w >> BigInt(o));
/** Unsigned `bits`-wide lane at bit offset `o`. */
export const ux = (w: bigint, o: number, bits: number): bigint => BigInt.asUintN(bits, w >> BigInt(o));
/** `w` with the `bits`-wide field at offset `o` replaced by the low bits of v (two's complement). */
export function put(w: bigint, o: number, bits: number, v: bigint): bigint {
  const sh = BigInt(o);
  const mask = ((1n << BigInt(bits)) - 1n) << sh;
  return (w & ~mask) | (BigInt.asUintN(bits, v) << sh);
}

export const lane16 = (w: bigint, i: number): bigint => sx(w, 16 * i, 16);
export const ulane16 = (w: bigint, i: number): bigint => ux(w, 16 * i, 16);
export const lane32 = (w: bigint, i: number): bigint => sx(w, 32 * i, 32);
/** Q.lane24: signed 24-bit lane at bit offset o. */
export const lane24 = (w: bigint, o: number): bigint => sx(w, o, 24);
/** Q.put16: the low 16 bits of v into lane i. */
export const put16 = (w: bigint, i: number, v: bigint): bigint => put(w, 16 * i, 16, v);

/** Q.minLaneU16 (n >= 1). */
export function minLaneU16(w: bigint, n: number): bigint {
  let mn = w & 0xffffn;
  for (let k = 1; k < n; k++) {
    const v = ux(w, 16 * k, 16);
    if (v < mn) mn = v;
  }
  return mn;
}

/** Q.maxLaneU16 (n >= 1). */
export function maxLaneU16(w: bigint, n: number): bigint {
  let mx = w & 0xffffn;
  for (let k = 1; k < n; k++) {
    const v = ux(w, 16 * k, 16);
    if (v > mx) mx = v;
  }
  return mx;
}

/** Q.rotr16: rotated right by k 16-bit lanes (k < 16); EVM shl by 256 is 0. */
export function rotr16(w: bigint, k: number): bigint {
  const sh = BigInt(16 * k);
  return (w >> sh) | ((w << (256n - sh)) & M256);
}

/* ------------------------------------------------------------------------------------------------ rounding */

/** Q.rshift: v / 2^s rounded half to even (arithmetic shift); s = 0 returns v. */
export function rshift(v: bigint, s: bigint | number): bigint {
  const sh = BigInt(s);
  if (sh === 0n) return v;
  let q = v >> sh;
  const rem = v - (q << sh);
  const half = 1n << (sh - 1n);
  if (rem > half || (rem === half && (q & 1n) === 1n)) q += 1n;
  return q;
}

/** Q.div: n / d rounded half to even, d > 0 (Solidity's truncating `/` and `%`, then the floor fix-up). */
export function div(n: bigint, d: bigint): bigint {
  let q = n / d;
  let r = n % d;
  if (r < 0n) {
    q -= 1n;
    r += d;
  }
  const twice = 2n * r;
  if (twice > d || (twice === d && (q & 1n) === 1n)) q += 1n;
  return q;
}

/** Q.floorDiv, d > 0. */
export function floorDiv(n: bigint, d: bigint): bigint {
  let q = n / d;
  if (n % d < 0n) q -= 1n;
  return q;
}

/** Q.udivHE: unsigned n / d, half to even, d > 0. */
export function udivHE(n: bigint, d: bigint): bigint {
  if (d === 0n) throw new Error("Panic(0x12)");
  let q = n / d;
  const r = n - q * d;
  const rest = d - r;
  if (r > rest || (r === rest && (q & 1n) === 1n)) q += 1n;
  return q;
}

/** EVM sdiv rounded toward minus infinity (the e-process's floor divisions), d > 0. */
const sfloor = (n: bigint, d: bigint): bigint => {
  let q = n / d;
  if (n < 0n && n % d !== 0n) q -= 1n;
  return q;
};

export const clamp = (v: bigint, lo: bigint, hi: bigint): bigint => (v < lo ? lo : v > hi ? hi : v);
export const sat16 = (v: bigint): bigint => clamp(v, -32768n, 32767n);
export const sat24 = (v: bigint): bigint => clamp(v, -(1n << 23n), (1n << 23n) - 1n);
export const sat32 = (v: bigint): bigint => clamp(v, -(1n << 31n), (1n << 31n) - 1n);
export const satU32 = (v: bigint): bigint => clamp(v, 0n, U32_MAX);
export const bmax = (a: bigint, b: bigint): bigint => (a > b ? a : b);
export const bmin = (a: bigint, b: bigint): bigint => (a < b ? a : b);

/* ------------------------------------------------------------------------------------------------ Q.sol */

/** Q.uQ24: tba / tsa in Q24, half to even; 0 when tsa = 0; saturates at 2^32 - 1. */
export function uQ24(tsa: bigint, tba: bigint): bigint {
  if (tsa === 0n) return 0n;
  const u = div(tba << 24n, tsa);
  return u > U32_MAX ? U32_MAX : u;
}

/** Q.toQ15: Q24 to uint16 Q15 (half to even, saturating). */
export function toQ15(uQ24_: bigint): bigint {
  const v = rshift(uQ24_, 9);
  return v > 0xffffn ? 0xffffn : v;
}

/** Q.toQ20: Q24 to uint24 Q20 (half to even, saturating). */
export function toQ20(uQ24_: bigint): bigint {
  const v = rshift(uQ24_, 4);
  return v > 0xffffffn ? 0xffffffn : v;
}

/** Q.q15Clamped: a Q24 forecast clamped to [0, 1] as Q15. */
export function q15Clamped(q: bigint): bigint {
  if (q <= 0n) return 0n;
  if (q >= Q24) return Q15;
  return rshift(q, 9);
}

/** Q.q15Wide (D43): a Q24 forecast on the committed lane grid [0, 65,535] (Q15), half to even before the clamp. */
export function q15Wide(q: bigint): bigint {
  if (q <= 0n) return 0n;
  const v = rshift(q, 9);
  return v > 0xffffn ? 0xffffn : v;
}

/** Q.storeWad (D43): min(q15, 2^15) * 1e18 / 2^15, exact. */
export const storeWad = (q15: bigint): bigint => (q15 > 32768n ? 32768n : q15) * WAD_PER_Q15;

/** D44's scored value of a lane: min(lane, 2^15) when `cap` (the default), else the lane (D43). */
export const scored = (q: bigint, cap: boolean): bigint => (cap && q > Q15 ? Q15 : q);

const LN2_Q24 = 11_629_080n;
const EXP_CUTOFF_Q24 = 285_212_672n;
const ONE48 = 1n << 48n;

/** Q.expNegQ24: e^{-x} in Q24 for x >= 0 in Q24. */
export function expNegQ24(xQ24: bigint): bigint {
  if (xQ24 >= EXP_CUTOFF_Q24) return 0n;
  const k = xQ24 / LN2_Q24;
  const x = (xQ24 - k * LN2_Q24) << 24n;
  let t = ONE48 - x / 10n;
  for (let n = 9n; n >= 2n; n--) t = ONE48 - ((x * t) >> 48n) / n;
  t = ONE48 - ((x * t) >> 48n);
  const s = 24n + k;
  let r = t >> s;
  const rem = t - (r << s);
  const half = 1n << (s - 1n);
  if (rem > half || (rem === half && (r & 1n) === 1n)) r += 1n;
  return r;
}

/** Q.ln1pQ24: ln(1 + x) for |x| <= 1/2, x in Q48, Q24 rounded down (series to t^23, each term truncated). */
export function ln1pQ24(xQ48: bigint): bigint {
  const x = xQ48 << 16n; // Q64
  const t = (x << 64n) / ((1n << 65n) + x); // sdiv: truncated toward zero
  const t2 = (t * t) >> 64n; // sar
  let term = t;
  let sum = t;
  for (let k = 3n; k < 24n; k += 2n) {
    term = (term * t2) >> 64n;
    sum += term / k; // sdiv
  }
  return (sum << 1n) >> 40n; // floor
}

/* ------------------------------------------------------------------------------------------------ ForesightScore */

export const THETA_LO_Q24 = -3_355_443n;
export const THETA_HI_Q24 = 5_033_165n;
export const TENTH_Q24 = 1_677_722n;
const ONS_C_Q24 = 37_225_304n;

/** ForesightScore.loss10: 10 rho(y, q) in Q15, exact (q > y: q - y; else 9 (y - q)). */
export const loss10 = (y: bigint, q: bigint): bigint => (q > y ? q - y : 9n * (y - q));

/**
 * ForesightScore.aci (and labelV12's assembly, which is the same integer): theta + rshift_halfEven(gamma (1{miss}
 * 2^24 - 1,677,722), 24), clamped to [-0.2, 0.3]; returns [theta', hit].
 */
export function aci(theta: bigint, gamma: bigint, miss: boolean): [bigint, number] {
  const err = (miss ? Q24 : 0n) - TENTH_Q24;
  const t = theta + rshift(gamma * err, 24);
  if (t < THETA_LO_Q24) return [THETA_LO_Q24, 1];
  if (t > THETA_HI_Q24) return [THETA_HI_Q24, 1];
  return [t, 0];
}

export const HX_V_MASK = (1n << 160n) - 1n;
export const HEDGE_INIT = (32768n << 160n) | (32768n << 176n) | (32768n << 192n) | (32768n << 208n) | (32768n << 224n);
const HEDGE_DIV = 327_680n;
const INT32_MIN = -(1n << 31n);

/** ForesightScore.hedgeRebuildCache: m_i = rshift_halfEven(expNegQ24(-v_i), 9); v_i >= 0 counts as 32,768. */
export function hedgeRebuildCache(hx: bigint): bigint {
  let out = hx & HX_V_MASK;
  for (let i = 0; i < 5; i++) {
    const v = lane32(hx, i);
    let m = 32768n;
    if (v < 0n) m = rshift(expNegQ24(-v), 9);
    out |= m << BigInt(160 + 16 * i);
  }
  return out;
}

/** ForesightScore.hedgeStep: one Hedge update of `hx` with the five 10-rho-Q15 losses [CP1, CP2, CP3, ESN, LIN]. */
export function hedgeStep(hx: bigint, losses: readonly bigint[], betaQ24: bigint): bigint {
  let lmin = losses[0]!;
  for (let i = 1; i < 5; i++) if (losses[i]! < lmin) lmin = losses[i]!;
  const a = losses.map((l, i) => lane32(hx, i) - udivHE(betaQ24 * (l - lmin), HEDGE_DIV));
  let mx = a[0]!;
  for (let i = 1; i < 5; i++) if (a[i]! > mx) mx = a[i]!;
  let v = 0n;
  for (let i = 0; i < 5; i++) {
    let ai = a[i]! - mx;
    if (ai < INT32_MIN) ai = INT32_MIN;
    v |= BigInt.asUintN(32, ai) << BigInt(32 * i);
  }
  return hedgeRebuildCache(v);
}

/** ring word 2 lanes (FR.LANE_*). */
export const LANE = { CP2: 80, CP3: 96, F9: 128, ESN: 144, PUB: 192, CP1: 208, LIN: 224, FRZ: 240 } as const;

/**
 * ForesightScore.mixQ15: q15Wide(udivHE((sum m_i q_i) << 9, sum m_i) + thetaEns), the experts [CP1 208, CP2 80, CP3
 * 96, ESN 144, LIN 224] with the cached weights of hx; an all-zero cache is read as uniform.
 */
export function mixQ15(hx: bigint, w2: bigint, thetaEnsQ24: bigint): bigint {
  let m = [0, 1, 2, 3, 4].map((i) => ux(hx, 160 + 16 * i, 16));
  let den = m.reduce((a, b) => a + b, 0n);
  if (den === 0n) {
    m = [1n, 1n, 1n, 1n, 1n];
    den = 5n;
  }
  const lanes = [LANE.CP1, LANE.CP2, LANE.CP3, LANE.ESN, LANE.LIN];
  let num = 0n;
  for (let i = 0; i < 5; i++) num += m[i]! * ux(w2, lanes[i]!, 16);
  return q15Wide(udivHE(num << 9n, den) + thetaEnsQ24);
}

/** One e-process lane {ln E (int48, Q24), lambda (uint24, Q24), A (uint56, Q24)}, 128 bits of a lanes word. */
export const LANE_INIT = 1n << 96n; // ln E = 0, lambda = 0, A = 1 (Q24 at bit 72)
export const SHADOW_INIT = BigInt("0x" + "8000".repeat(16));

/**
 * The lane update of ForesightScore.eprocessV12 (spec 4.3), on one 128-bit lane: d = floor(2^24 num / den) clamped
 * to [-2^24, 2^24]; ln E += ln1p(lambda d) (floored, through the written-out series that equals Q.ln1pQ24); z =
 * floor(d 2^24 / (2^24 + floor(lambda d / 2^24))); A += floor(z^2 / 2^24); lambda = clamp(lambda + floor(c z / A),
 * 0, 1/2); ln E saturated to int48, A to uint56. Returns [lane', logE].
 */
export function eprocessLane(lane: bigint, num: bigint, den: bigint): [bigint, bigint] {
  let d = sfloor(num << 24n, den);
  if (d > Q24) d = Q24;
  if (d < -Q24) d = -Q24;
  let logE = sx(lane, 0, 48);
  let lam = ux(lane, 48, 24);
  let A = ux(lane, 72, 56);
  const x48 = lam * d;
  logE += ln1pQ24(x48);
  const dz = Q24 + (x48 >> 24n);
  const z = sfloor(d << 24n, dz);
  A += (z * z) >> 24n;
  lam += sfloor(ONS_C_Q24 * z, A);
  if (lam < 0n) lam = 0n;
  if (lam > 0x800000n) lam = 0x800000n;
  if (logE > 0x7fffffffffffn) logE = 0x7fffffffffffn;
  if (logE < -0x800000000000n) logE = -0x800000000000n;
  if (A > 0xffffffffffffffn) A = 0xffffffffffffffn;
  const out = BigInt.asUintN(48, logE) | (lam << 48n) | (A << 72n);
  return [out, logE];
}

const M56 = (1n << 56n) - 1n;

/** ForesightScore.windowStatsV12: [ratio (Q24, saturating), coverage (Q24, floored), n, lRef]. */
export function windowStats(win: bigint): [bigint, bigint, bigint, bigint] {
  const n = (win >> 240n) & 0x7fffn;
  const lPub = win & M56;
  const lRef = (win >> 56n) & M56;
  let ratio = lRef === 0n ? (lPub === 0n ? Q24 : U32_MAX) : (lPub << 24n) / lRef;
  if (ratio > U32_MAX) ratio = U32_MAX;
  const cov = n === 0n ? 0n : (((win >> 224n) & 0xffffn) << 24n) / n;
  return [ratio, cov, n, lRef];
}
