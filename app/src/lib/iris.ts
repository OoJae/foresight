// The Gate: Foresight's five-blade iris. One blade per learner (CP1, CP2, CP3, ESN, LIN); its opening follows the gate
// tier (closed, calibrated, earned). The same geometry draws the logo, the static poster and the 3D blades, so the mark
// is literally the object on the landing page, flattened.
//
// Construction: the pupil is a regular pentagon of radius r, turned by a swirl angle psi. Each pupil edge is extended
// past its end vertex until it meets the housing circle (radius R). Blade k is bounded by pupil edge k, that
// extension, the housing arc back to the previous edge's extension, and that extension: the five blades tile the
// aperture exactly at every opening, like a camera iris.

export const LEARNERS = ["CP1", "CP2", "CP3", "ESN", "LIN"] as const;

/** Openness of each gate tier (0 closed, 1 fully open). The page never shows the iris fully open. */
export const TIER_OPENNESS = { closed: 0.03, calibrated: 0.46, earned: 0.8 } as const;

export interface Pt {
  x: number;
  y: number;
}

const TAU = Math.PI * 2;
const clamp01 = (v: number) => (v < 0 ? 0 : v > 1 ? 1 : v);

/** The pupil pentagon's vertices for openness o (counterclockwise). */
export function pupil(o: number, R = 1): Pt[] {
  const k = clamp01(o);
  const r = R * (0.02 + 0.84 * k);
  const psi = -0.95 + 0.95 * k + Math.PI / 2;
  return Array.from({ length: 5 }, (_, i) => ({ x: r * Math.cos(psi + (i * TAU) / 5), y: r * Math.sin(psi + (i * TAU) / 5) }));
}

/** Where the ray from p along unit direction d leaves the circle of radius R (p inside the circle). */
function exitPoint(p: Pt, d: Pt, R: number): Pt {
  const b = p.x * d.x + p.y * d.y;
  const c = p.x * p.x + p.y * p.y - R * R;
  const t = -b + Math.sqrt(Math.max(b * b - c, 0));
  return { x: p.x + d.x * t, y: p.y + d.y * t };
}

export interface Blade {
  /** Index 0..4, the learner it stands for. */
  index: number;
  /** Outline: pupil edge (v_k, v_k+1), the extension to the rim (a_k), the rim arc, then back from a_k-1 to v_k. */
  v0: Pt;
  v1: Pt;
  a1: Pt;
  a0: Pt;
  /** The rim arc from a1 back to a0, clockwise, as points (excluding both ends). */
  arc: Pt[];
}

/** The five blades for openness o in [0, 1], housing radius R. */
export function blades(o: number, R = 1, arcSteps = 20): Blade[] {
  const v = pupil(o, R);
  const ext = v.map((_, k) => {
    const a = v[k];
    const b = v[(k + 1) % 5];
    const len = Math.hypot(b.x - a.x, b.y - a.y) || 1;
    return exitPoint(b, { x: (b.x - a.x) / len, y: (b.y - a.y) / len }, R);
  });
  return v.map((_, k) => {
    const a1 = ext[k];
    const a0 = ext[(k + 4) % 5];
    let t1 = Math.atan2(a1.y, a1.x);
    const t0 = Math.atan2(a0.y, a0.x);
    while (t1 < t0) t1 += TAU;
    const arc: Pt[] = [];
    for (let s = 1; s < arcSteps; s++) {
      const t = t1 - ((t1 - t0) * s) / arcSteps;
      arc.push({ x: R * Math.cos(t), y: R * Math.sin(t) });
    }
    return { index: k, v0: v[k], v1: v[(k + 1) % 5], a1, a0, arc };
  });
}

/** A blade's outline as a closed polygon. */
export function bladePolygon(b: Blade): Pt[] {
  return [b.v0, b.v1, b.a1, ...b.arc, b.a0];
}

const f = (n: number) => (Math.round(n * 1000) / 1000).toString();

/** A blade as an SVG path (centre cx, cy, scale s: y flipped so +y is up, as in the 3D scene). */
export function bladePath(b: Blade, s: number, cx: number, cy: number): string {
  const P = (p: Pt) => `${f(cx + p.x * s)} ${f(cy - p.y * s)}`;
  const r = Math.hypot(b.a1.x, b.a1.y) * s;
  return `M${P(b.v0)} L${P(b.v1)} L${P(b.a1)} A${f(r)} ${f(r)} 0 0 1 ${P(b.a0)} Z`;
}

export interface IrisSvgOptions {
  size?: number;
  /** Blade fill, separator stroke, rim stroke, pupil fill. */
  blade?: string;
  seam?: string;
  rim?: string;
  pupil?: string;
  /** Draw a soft glow behind the pupil (the "light through the iris"). */
  glow?: boolean;
  title?: string;
}

/** The iris as a standalone SVG string (the logo, the favicon and the static poster). */
export function irisSvg(o: number, opts: IrisSvgOptions = {}): string {
  const size = opts.size ?? 512;
  const c = size / 2;
  const s = size * 0.44;
  const blade = opts.blade ?? "#EDE8DE";
  const seam = opts.seam ?? "#0A0C10";
  const rim = opts.rim ?? "#F2A93B";
  const pupilFill = opts.pupil ?? "#F2A93B";
  const paths = blades(o, 1)
    .map((b) => `<path d="${bladePath(b, s, c, c)}" fill="${blade}" stroke="${seam}" stroke-width="${f(size * 0.012)}" stroke-linejoin="round"/>`)
    .join("");
  const pent = pupil(o, 1)
    .map((p, i) => `${i ? "L" : "M"}${f(c + p.x * s)} ${f(c - p.y * s)}`)
    .join(" ");
  const glow = opts.glow
    ? `<defs><radialGradient id="g" cx="50%" cy="50%" r="50%"><stop offset="0" stop-color="${pupilFill}" stop-opacity="0.9"/><stop offset="1" stop-color="${pupilFill}" stop-opacity="0"/></radialGradient></defs><circle cx="${c}" cy="${c}" r="${f(s * 0.95)}" fill="url(#g)"/>`
    : "";
  const title = opts.title ? `<title>${opts.title}</title>` : "";
  return (
    `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${size} ${size}" width="${size}" height="${size}" role="img">${title}` +
    `${glow}<path d="${pent} Z" fill="${pupilFill}"/>${paths}` +
    `<circle cx="${c}" cy="${c}" r="${f(s)}" fill="none" stroke="${rim}" stroke-width="${f(size * 0.018)}"/></svg>`
  );
}
