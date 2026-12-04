// The hero chart (pitch section 4.1): the replayed KelpDAO crunch from reports/demo/demo.json's `hero` series. Two
// lines on one utilization axis (the market's actual peak utilization, dashed; the published q90, solid), the gate's
// open intervals shaded, the vault's runs as ticks above the plot, other lenders' withdrawals as a rug, named
// moments, and two strips sharing the time axis: the network's marginal effect in bp against the threshold for acting,
// and the ensemble minus the tuned rule. Hover or arrow keys move a crosshair; a table view holds every value.
//
// Nothing here generates data: it draws only a validated series from the committed file.

import { useEffect, useMemo, useRef, useState, type JSX, type KeyboardEvent, type PointerEvent } from "react";

import { bp, pct } from "../lib/format.ts";
import type { ChainInfo, HeroSeries } from "../lib/site-data.ts";

/** The threshold for acting: a published forecast must move by 2 percentage points (spec 3.5, `_material`). */
export const THRESHOLD_BP = 200;

export interface HeroLayout {
  width: number;
  left: number;
  right: number;
  top: number;
  mainH: number;
  rugH: number;
  axisH: number;
  stripH: number;
  stripGap: number;
  height: number;
}

/** Height of one row of the in-SVG legend. */
const LEGEND_ROW = 22;

/** `legend`: false, true (one legend row) or the number of legend rows drawn inside the SVG above the plot. */
export function heroLayout(width: number, legend: boolean | number = false): HeroLayout {
  const w = Math.max(320, Math.round(width));
  const narrow = w < 560;
  const rows = legend === true ? 1 : legend === false ? 0 : Math.max(0, legend);
  const l = { width: w, left: narrow ? 40 : 48, right: narrow ? 8 : 16, top: 26 + LEGEND_ROW * rows, mainH: narrow ? 200 : 260, rugH: 16, axisH: 22, stripH: narrow ? 58 : 70, stripGap: 30 };
  return { ...l, height: l.top + l.mainH + l.rugH + l.axisH + 2 * (l.stripGap + l.stripH) + 6 };
}

/** Estimated width of an SVG text label at the chart's 11px font (a little wide, so labels never touch). */
export function labelWidth(text: string): number {
  return Math.ceil(text.length * 6.2);
}

export interface MarkerPlace {
  x: number;
  anchor: "start" | "end";
  row: number;
}

/**
 * Places the named moments' labels: right of their line, or left of it when they would run past the plot's right
 * edge, each on the lowest row (counted up from the plot's floor) where it does not overlap an earlier label. The
 * crunch's lines sit near 100%, so the labels stay clear of them at the bottom of the plot.
 */
export function placeMarkers(xs: number[], labels: string[], left: number, right: number): MarkerPlace[] {
  const order = xs.map((_, i) => i).sort((a, b) => xs[a] - xs[b]);
  const rowEnds: number[] = [];
  const out: MarkerPlace[] = new Array(xs.length);
  for (const i of order) {
    const w = labelWidth(labels[i]);
    const anchor = xs[i] + 4 + w > right && xs[i] - 4 - w >= left ? "end" : "start";
    const x = anchor === "start" ? xs[i] + 4 : xs[i] - 4;
    const [a, b] = anchor === "start" ? [x, x + w] : [x - w, x];
    let row = rowEnds.findIndex((end) => end + 8 <= a);
    if (row < 0) row = rowEnds.length;
    rowEnds[row] = Math.max(rowEnds[row] ?? -Infinity, b);
    out[i] = { x, anchor, row };
  }
  return out;
}

/** Linear scale. */
export function scale(d0: number, d1: number, r0: number, r1: number) {
  const k = d1 === d0 ? 0 : (r1 - r0) / (d1 - d0);
  return (v: number) => r0 + (v - d0) * k;
}

/** Time ticks at a round step (minutes) giving about `target` ticks. */
export function timeTicks(t0: number, t1: number, target = 6): number[] {
  const steps = [5, 10, 15, 20, 30, 60, 120, 180, 360].map((m) => m * 60);
  const span = Math.max(1, t1 - t0);
  const step = steps.find((s) => span / s <= target) ?? steps[steps.length - 1];
  const out: number[] = [];
  for (let t = Math.ceil(t0 / step) * step; t <= t1; t += step) out.push(t);
  return out;
}

export function hhmm(t: number): string {
  return new Date(t * 1000).toISOString().slice(11, 16);
}

/** A symmetric bp domain that always shows `floor` (the threshold strip keeps the threshold in view). */
export function symDomain(values: (number | null)[], floor: number): number {
  const m = values.reduce<number>((a, v) => (v === null ? a : Math.max(a, Math.abs(v))), 0);
  const raw = Math.max(m, floor) * 1.15;
  const nice = [1, 2, 2.5, 5, 10];
  const mag = 10 ** Math.floor(Math.log10(raw));
  return (nice.find((n) => n * mag >= raw) ?? 10) * mag;
}

function linePath(xs: number[], ys: (number | null)[]): string {
  let d = "";
  let pen = false;
  for (let i = 0; i < xs.length; i++) {
    const y = ys[i];
    if (y === null || !Number.isFinite(y)) {
      pen = false;
      continue;
    }
    d += `${pen ? "L" : "M"}${xs[i].toFixed(1)},${y.toFixed(1)}`;
    pen = true;
  }
  return d;
}

/** Index of the tick nearest to time t. */
export function nearestIndex(ts: number[], t: number): number {
  let lo = 0;
  let hi = ts.length - 1;
  while (hi - lo > 1) {
    const mid = (lo + hi) >> 1;
    if (ts[mid] <= t) lo = mid;
    else hi = mid;
  }
  return Math.abs(ts[hi] - t) < Math.abs(ts[lo] - t) ? hi : lo;
}

/** The static drawing (no state): used by the interactive chart and by tests. */
export function HeroSvg({
  hero,
  width,
  hover = null,
  explorer = null,
  onPointerMove,
  onKeyDown,
  legend = false,
}: {
  hero: HeroSeries;
  width: number;
  hover?: number | null;
  explorer?: ChainInfo | null;
  onPointerMove?: (e: PointerEvent<SVGSVGElement>) => void;
  onKeyDown?: (e: KeyboardEvent<SVGSVGElement>) => void;
  /** Draw the legend inside the SVG (the standalone figure; the page has an HTML legend). */
  legend?: boolean;
}) {
  const legendPlaces = legend ? svgLegendPlaces(hero.market, Math.max(320, Math.round(width)) - 16) : null;
  const L = heroLayout(width, legendPlaces ? legendPlaces.rows : false);
  const t0 = hero.t[0];
  const t1 = hero.t[hero.t.length - 1];
  const x = scale(t0, t1, L.left, L.width - L.right);
  const mainTop = L.top;
  const mainBottom = L.top + L.mainH;
  const y = scale(0, 1, mainBottom, mainTop);
  const xs = hero.t.map(x);
  const rugTop = mainBottom;
  const axisY = rugTop + L.rugH;
  const s1Top = axisY + L.axisH + L.stripGap;
  const s2Top = s1Top + L.stripH + L.stripGap;
  const d1 = symDomain(hero.netBp, THRESHOLD_BP);
  const d2 = symDomain(hero.ensMinusRuleBp, 10);
  const y1 = scale(-d1, d1, s1Top + L.stripH, s1Top);
  const y2 = scale(-d2, d2, s2Top + L.stripH, s2Top);
  const maxEth = hero.withdrawals.reduce((a, w) => Math.max(a, w.eth), 0);
  const rug = (eth: number) => (maxEth > 0 ? 2 + (L.rugH - 4) * Math.sqrt(eth / maxEth) : 0);
  const ticks = timeTicks(t0, t1, L.width < 560 ? 4 : 7);
  const right = L.width - L.right;
  const markerPlaces = placeMarkers(
    hero.markers.map((m) => x(m.t)),
    hero.markers.map((m) => m.label),
    L.left,
    right,
  );

  return (
    <svg
      viewBox={`0 0 ${L.width} ${L.height}`}
      width={L.width}
      height={L.height}
      tabIndex={onKeyDown ? 0 : undefined}
      onPointerMove={onPointerMove}
      onKeyDown={onKeyDown}
      role="img"
      aria-label={`${hero.label.replace(/\.\s*$/, "")}. Utilization and the published q90 of ${hero.market} from ${hhmm(t0)} to ${hhmm(t1)} UTC, with the network's marginal effect and the ensemble minus the tuned rule in basis points below. A table of every value follows the chart.`}
    >
      {legendPlaces ? <SvgLegend places={legendPlaces} /> : null}
      {/* gate open */}
      {hero.gate.map(([a, b], i) => (
        <rect
          key={`g${i}`}
          x={x(Math.max(a, t0))}
          y={mainTop}
          width={Math.max(1, x(Math.min(b, t1)) - x(Math.max(a, t0)))}
          height={L.mainH}
          fill="var(--gate-wash)"
        />
      ))}
      {/* grid and y axis (utilization) */}
      {[0, 0.25, 0.5, 0.75, 1].map((v) => (
        <g key={`y${v}`}>
          <line x1={L.left} x2={right} y1={y(v)} y2={y(v)} stroke={v === 0 ? "var(--axis)" : "var(--grid)"} strokeWidth={1} />
          <text x={L.left - 6} y={y(v) + 4} textAnchor="end">
            {`${Math.round(v * 100)}%`}
          </text>
        </g>
      ))}
      {/* named moments */}
      {hero.markers.map((m, i) => (
        <g key={`m${i}`}>
          <line x1={x(m.t)} x2={x(m.t)} y1={mainTop} y2={mainBottom} stroke="var(--rule-strong)" strokeWidth={1} />
          <text
            x={markerPlaces[i].x}
            y={mainBottom - 8 - markerPlaces[i].row * 14}
            textAnchor={markerPlaces[i].anchor}
            style={{ paintOrder: "stroke", stroke: "var(--surface)", strokeWidth: 3 }}
          >
            {m.label}
          </text>
        </g>
      ))}
      {/* lines: actual peak utilization (dashed), published q90 (solid) */}
      <path d={linePath(xs, hero.uPeak.map(y))} fill="none" stroke="var(--series-u)" strokeWidth={2} strokeDasharray="6 4" strokeLinejoin="round" strokeLinecap="round" />
      <path d={linePath(xs, hero.q90.map(y))} fill="none" stroke="var(--series-q90)" strokeWidth={2} strokeLinejoin="round" strokeLinecap="round" />
      {/* vault runs, above the plot */}
      {hero.runs.map((r, i) => {
        const tick = (
          <line
            x1={x(r.t)}
            x2={x(r.t)}
            y1={mainTop - 14}
            y2={mainTop - 2}
            stroke={r.by === "foresight" ? "var(--series-q90)" : "var(--ink-3)"}
            strokeWidth={r.by === "foresight" ? 3 : 2}
            strokeLinecap="round"
          >
            <title>{`${r.by === "foresight" ? "Foresight poke" : "team trigger"} at ${hhmm(r.t)} UTC${r.tx ? ` (${r.tx})` : ""}`}</title>
          </line>
        );
        return r.tx && explorer ? (
          <a key={`r${i}`} href={`${explorer.explorer}/tx/${r.tx}`} target="_blank" rel="noopener noreferrer">
            {tick}
          </a>
        ) : (
          <g key={`r${i}`}>{tick}</g>
        );
      })}
      {/* withdrawals rug: bars standing on the time axis, height by size */}
      <line x1={L.left} x2={right} y1={axisY} y2={axisY} stroke="var(--axis)" />
      {hero.withdrawals.map((w, i) => (
        <rect key={`w${i}`} x={x(w.t) - 1.5} y={axisY - rug(w.eth)} width={3} height={rug(w.eth)} fill="var(--ink-2)" opacity={0.75}>
          <title>{`withdrawal of ${w.eth.toFixed(2)} ETH at ${hhmm(w.t)} UTC`}</title>
        </rect>
      ))}
      {/* time axis */}
      {ticks.map((t) => (
        <g key={`t${t}`}>
          <line x1={x(t)} x2={x(t)} y1={axisY} y2={axisY + 4} stroke="var(--axis)" />
          <text x={x(t)} y={axisY + 16} textAnchor={x(t) - L.left < 20 ? "start" : right - x(t) < 20 ? "end" : "middle"}>
            {hhmm(t)}
          </text>
        </g>
      ))}
      <text x={L.left - 6} y={axisY + 16} textAnchor="end">
        UTC
      </text>
      {/* strip 1: the network's marginal effect, bp, threshold dashed */}
      <text className="strip-title" x={L.left} y={s1Top - 8}>
        The network's marginal effect (bp)
      </text>
      <StripScale y={y1} d={d1} left={L.left} right={right} />
      {[THRESHOLD_BP, -THRESHOLD_BP].map((v) =>
        Math.abs(v) <= d1 ? (
          <g key={`th${v}`}>
            <line x1={L.left} x2={right} y1={y1(v)} y2={y1(v)} stroke="var(--ink-3)" strokeDasharray="4 3" />
            <text x={right} y={y1(v) + (v > 0 ? -3 : 11)} textAnchor="end">
              {`${v > 0 ? "+" : "−"}${THRESHOLD_BP} bp: threshold for acting`}
            </text>
          </g>
        ) : null,
      )}
      <path d={linePath(xs, hero.netBp.map((v) => (v === null ? null : y1(v))))} fill="none" stroke="var(--series-q90)" strokeWidth={2} strokeLinejoin="round" />
      {/* strip 2: ensemble minus tuned rule, bp */}
      <text className="strip-title" x={L.left} y={s2Top - 8}>
        Ensemble minus the tuned rule (bp)
      </text>
      <StripScale y={y2} d={d2} left={L.left} right={right} />
      <path d={linePath(xs, hero.ensMinusRuleBp.map((v) => (v === null ? null : y2(v))))} fill="none" stroke="var(--ink-2)" strokeWidth={2} strokeLinejoin="round" />
      {/* crosshair */}
      {hover !== null && hover >= 0 && hover < xs.length ? (
        <g pointerEvents="none">
          <line x1={xs[hover]} x2={xs[hover]} y1={mainTop} y2={s2Top + L.stripH} stroke="var(--ink-2)" strokeWidth={1} />
          <circle cx={xs[hover]} cy={y(hero.q90[hover])} r={4} fill="var(--series-q90)" stroke="var(--surface)" strokeWidth={2} />
          <circle cx={xs[hover]} cy={y(hero.uPeak[hover])} r={4} fill="var(--series-u)" stroke="var(--surface)" strokeWidth={2} />
        </g>
      ) : null}
    </svg>
  );
}

/**
 * A strip's scale: a faint line at each edge (+d and −d bp) and the zero line, each labelled at its own height in the
 * left margin, as the utilization axis is. The labels sit on the lines they name, so the edge's "+d" is never read as
 * the threshold line just inside it, which carries its own label at the right.
 */
export function StripScale({ y, d, left, right }: { y: (v: number) => number; d: number; left: number; right: number }) {
  return (
    <g data-strip-scale={d}>
      {[d, 0, -d].map((v) => (
        <g key={v}>
          <line x1={left} x2={right} y1={y(v)} y2={y(v)} stroke={v === 0 ? "var(--axis)" : "var(--grid)"} strokeWidth={1} />
          <text x={left - 6} y={y(v) + 4} textAnchor="end">
            {v > 0 ? `+${v}` : v < 0 ? `−${-v}` : "0"}
          </text>
        </g>
      ))}
    </g>
  );
}

/** The in-SVG legend's items: label and key. */
function legendItems(market: string): [string, JSX.Element][] {
  return [
    ["published q90", <line key="k" x1={0} x2={18} y1={0} y2={0} stroke="var(--series-q90)" strokeWidth={2} />],
    [`actual peak utilization, ${market}`, <line key="k" x1={0} x2={18} y1={0} y2={0} stroke="var(--series-u)" strokeWidth={2} strokeDasharray="6 4" />],
    ["gate open", <rect key="k" x={2} y={-5} width={14} height={10} fill="var(--gate-wash)" stroke="var(--rule-strong)" />],
    ["team trigger", <line key="k" x1={9} x2={9} y1={-6} y2={6} stroke="var(--ink-3)" strokeWidth={2} />],
    ["Foresight poke", <line key="k" x1={9} x2={9} y1={-6} y2={6} stroke="var(--series-q90)" strokeWidth={3} />],
    ["other lenders' withdrawals", <rect key="k" x={7.5} y={-6} width={3} height={12} fill="var(--ink-2)" opacity={0.75} />],
  ];
}

interface LegendPlaces {
  items: { label: string; key: JSX.Element; x: number; row: number }[];
  rows: number;
}

/** Lays the legend's items out left to right from the plot's left edge, wrapping to a new row before `maxX`. */
export function svgLegendPlaces(market: string, maxX: number): LegendPlaces {
  const left = 48;
  let x = left;
  let row = 0;
  const items = legendItems(market).map(([label, key]) => {
    const w = 24 + labelWidth(label);
    if (x > left && x + w > maxX) {
      row += 1;
      x = left;
    }
    const at = { label, key, x, row };
    x += w + 18;
    return at;
  });
  return { items, rows: row + 1 };
}

/** The legend drawn inside the SVG, above the plot (one row, or more when the figure is narrow). */
function SvgLegend({ places }: { places: LegendPlaces }) {
  return (
    <g>
      {places.items.map(({ label, key, x, row }) => (
        <g key={label} transform={`translate(${x}, ${12 + row * LEGEND_ROW})`}>
          {key}
          <text x={24} y={4}>
            {label}
          </text>
        </g>
      ))}
    </g>
  );
}

function useWidth(fallback: number) {
  const ref = useRef<HTMLDivElement>(null);
  const [w, setW] = useState(fallback);
  useEffect(() => {
    const el = ref.current;
    if (!el || typeof ResizeObserver === "undefined") return;
    const ro = new ResizeObserver((entries) => setW(entries[0].contentRect.width));
    ro.observe(el);
    setW(el.getBoundingClientRect().width || fallback);
    return () => ro.disconnect();
  }, [fallback]);
  return [ref, w] as const;
}

export function HeroChart({ hero, explorer = null }: { hero: HeroSeries; explorer?: ChainInfo | null }) {
  const [ref, width] = useWidth(760);
  const [hover, setHover] = useState<number | null>(null);
  const L = useMemo(() => heroLayout(width), [width]);
  const x = scale(hero.t[0], hero.t[hero.t.length - 1], L.left, L.width - L.right);

  const onMove = (e: PointerEvent<SVGSVGElement>) => {
    const box = e.currentTarget.getBoundingClientRect();
    const px = ((e.clientX - box.left) / box.width) * L.width;
    const t = hero.t[0] + ((px - L.left) / (L.width - L.right - L.left)) * (hero.t[hero.t.length - 1] - hero.t[0]);
    setHover(nearestIndex(hero.t, t));
  };
  const onKey = (e: KeyboardEvent<SVGSVGElement>) => {
    if (e.key === "ArrowRight" || e.key === "ArrowLeft") {
      e.preventDefault();
      const step = e.key === "ArrowRight" ? 1 : -1;
      setHover((h) => Math.min(hero.t.length - 1, Math.max(0, (h ?? (step > 0 ? -1 : hero.t.length)) + step)));
    } else if (e.key === "Escape") setHover(null);
  };

  const tipLeft = hover === null ? 0 : (x(hero.t[hover]) / L.width) * 100;
  return (
    <div className="hero-chart">
      <div className="chart-legend" aria-hidden="true">
        <span className="key">
          <svg width="22" height="8">
            <line x1="1" x2="21" y1="4" y2="4" stroke="var(--series-q90)" strokeWidth="2" />
          </svg>
          published q90
        </span>
        <span className="key">
          <svg width="22" height="8">
            <line x1="1" x2="21" y1="4" y2="4" stroke="var(--series-u)" strokeWidth="2" strokeDasharray="6 4" />
          </svg>
          actual peak utilization, {hero.market}
        </span>
        <span className="key">
          <svg width="14" height="10">
            <rect width="14" height="10" fill="var(--gate-wash)" stroke="var(--rule-strong)" />
          </svg>
          gate open
        </span>
        <span className="key">
          <svg width="8" height="12">
            <line x1="4" x2="4" y1="1" y2="11" stroke="var(--ink-3)" strokeWidth="2" />
          </svg>
          team trigger
        </span>
        <span className="key">
          <svg width="8" height="12">
            <line x1="4" x2="4" y1="1" y2="11" stroke="var(--series-q90)" strokeWidth="3" />
          </svg>
          Foresight poke
        </span>
        <span className="key">
          <svg width="8" height="12">
            <rect x="3" y="3" width="2" height="9" fill="var(--ink-3)" />
          </svg>
          other lenders' withdrawals
        </span>
      </div>
      <div className="chart-frame" ref={ref}>
        <div onPointerLeave={() => setHover(null)}>
          {/* Drawn at the measured width, so its text keeps its size on a phone. */}
          <HeroSvg hero={hero} width={L.width} hover={hover} explorer={explorer} onPointerMove={onMove} onKeyDown={onKey} />
        </div>
        {hover !== null ? (
          <div
            className="tooltip"
            style={{ left: `clamp(0px, calc(${tipLeft}% + 12px), calc(100% - 13rem))`, top: `${L.top}px` }}
            role="status"
          >
            <strong>{hhmm(hero.t[hover])} UTC</strong>
            <div className="row">
              <svg width="14" height="6">
                <line x1="0" x2="14" y1="3" y2="3" stroke="var(--series-q90)" strokeWidth="2" />
              </svg>
              <span>published q90</span>
              <strong>{pct(hero.q90[hover])}</strong>
            </div>
            <div className="row">
              <svg width="14" height="6">
                <line x1="0" x2="14" y1="3" y2="3" stroke="var(--series-u)" strokeWidth="2" strokeDasharray="4 3" />
              </svg>
              <span>actual peak utilization</span>
              <strong>{pct(hero.uPeak[hover])}</strong>
            </div>
            <div className="row">
              <span />
              <span>network's marginal effect</span>
              <strong>{bp(hero.netBp[hover])}</strong>
            </div>
            <div className="row">
              <span />
              <span>ensemble minus tuned rule</span>
              <strong>{bp(hero.ensMinusRuleBp[hover])}</strong>
            </div>
          </div>
        ) : null}
      </div>
      <HeroTable hero={hero} />
    </div>
  );
}

/** The table view: every tick's values (the chart's accessible equivalent). */
export function HeroTable({ hero }: { hero: HeroSeries }) {
  return (
    <details>
      <summary>Table of every value ({hero.t.length} ticks)</summary>
      <div className="table-scroll" tabIndex={0}>
        <table>
          <thead>
            <tr>
              <th>Time (UTC)</th>
              <th className="num">Actual peak utilization</th>
              <th className="num">Published q90</th>
              <th className="num">Network's marginal effect</th>
              <th className="num">Ensemble minus tuned rule</th>
              <th>Gate</th>
            </tr>
          </thead>
          <tbody>
            {hero.t.map((t, i) => (
              <tr key={t}>
                <td className="num">{hhmm(t)}</td>
                <td className="num">{pct(hero.uPeak[i])}</td>
                <td className="num">{pct(hero.q90[i])}</td>
                <td className="num">{bp(hero.netBp[i])}</td>
                <td className="num">{bp(hero.ensMinusRuleBp[i])}</td>
                <td>{hero.gate.some(([a, b]) => t >= a && t <= b) ? "open" : "closed"}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </details>
  );
}
