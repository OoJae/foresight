// The two charts, drawn as static SVG at build time from the demo file's hero series (one series, one drawing, no
// numbers but the clock on the time axis; every other figure on screen is a labelled string from script.md).

const esc = (s) => String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");

/** HH:MM UTC */
function hhmm(t) {
  const d = new Date(t * 1000);
  return `${String(d.getUTCHours()).padStart(2, "0")}:${String(d.getUTCMinutes()).padStart(2, "0")}`;
}

function timeScale(t, x0, x1) {
  const a = t[0];
  const b = t[t.length - 1];
  return (v) => x0 + ((v - a) / (b - a)) * (x1 - x0);
}

/** Clock ticks every 30 minutes inside [t0, t1]. */
function clockTicks(t0, t1) {
  const step = 1800;
  const out = [];
  for (let v = Math.ceil(t0 / step) * step; v <= t1; v += step) out.push(v);
  return out;
}

const path = (pts) => pts.map(([x, y], i) => `${i ? "L" : "M"}${x.toFixed(1)},${y.toFixed(1)}`).join("");

function timeAxis(t, X, y, idp) {
  return clockTicks(t[0], t[t.length - 1])
    .map(
      (v, i) =>
        `<line x1="${X(v).toFixed(1)}" x2="${X(v).toFixed(1)}" y1="${y}" y2="${y + 10}" class="axis"/>` +
        `<text id="${idp}-tick-${i}" x="${X(v).toFixed(1)}" y="${y + 42}" text-anchor="middle" class="clock">${hhmm(v)}</text>`,
    )
    .join("");
}

/**
 * Beat one: the hero market's utilization (dashed) and the rug of other lenders' withdrawals, with the 99% line.
 * Returns {svg, width, height}. Ids: r1-u-clip (reveal rect), r1-rug-i (each withdrawal tick).
 */
export function chartUtilization(hero, { width, height, threshold, labels }) {
  const padL = 24;
  const padR = 96;
  const plotTop = 24;
  const plotH = height - 230;
  const rugTop = plotTop + plotH + 34;
  const rugH = 70;
  const axisY = rugTop + rugH + 8;
  const X = timeScale(hero.t, padL, width - padR);
  const lo = Math.min(Math.floor(Math.min(...hero.u) * 50) / 50, threshold - 0.04);
  const Y = (u) => plotTop + (1 - (u - lo) / (1 - lo)) * plotH;
  const uPath = path(hero.t.map((t, i) => [X(t), Y(Math.min(1, hero.u[i]))]));
  const maxEth = Math.max(...hero.withdrawals.map((w) => w.eth), 1e-9);
  const t0 = hero.t[0];
  const t1 = hero.t[hero.t.length - 1];
  const rug = hero.withdrawals
    .filter((w) => w.t >= t0 && w.t <= t1)
    .map((w, i) => {
      const h = 14 + (rugH - 14) * Math.sqrt(w.eth / maxEth);
      return `<rect id="r1-rug-${i}" class="rug" x="${(X(w.t) - 2.5).toFixed(1)}" y="${(rugTop + rugH - h).toFixed(1)}" width="5" height="${h.toFixed(1)}" rx="1.5"/>`;
    })
    .join("");
  const ty = Y(threshold);
  const svg =
    `<svg id="r1-svg" viewBox="0 0 ${width} ${height}" width="${width}" height="${height}" xmlns="http://www.w3.org/2000/svg">` +
    `<defs><clipPath id="r1-u-clip-path"><rect id="r1-u-clip" x="0" y="0" width="${width}" height="${height}"/></clipPath></defs>` +
    `<line x1="${padL}" x2="${width - padR}" y1="${ty.toFixed(1)}" y2="${ty.toFixed(1)}" class="ref"/>` +
    `<text x="${width - padR + 12}" y="${(ty + 10).toFixed(1)}" class="ref-label">${esc(labels.ref)}</text>` +
    `<line x1="${padL}" x2="${width - padR}" y1="${plotTop + plotH}" y2="${plotTop + plotH}" class="axis"/>` +
    `<path d="${uPath}" class="u-line" clip-path="url(#r1-u-clip-path)"/>` +
    `<text id="r1-u-label" x="${padL + 8}" y="${plotTop + plotH - 14}" class="series-label u">${esc(labels.u)}</text>` +
    `<text id="r1-rug-label" x="${padL + 8}" y="${rugTop - 8}" class="series-label rug-l">${esc(labels.rug)}</text>` +
    `<line x1="${padL}" x2="${width - padR}" y1="${rugTop + rugH}" y2="${rugTop + rugH}" class="axis"/>` +
    rug +
    timeAxis(hero.t, X, axisY, "r1") +
    `<text x="${padL}" y="${axisY + 42}" class="clock">UTC</text>` +
    `</svg>`;
  return { svg, width, height };
}

/**
 * Beat three: the published forecast (q90) over the hero market's utilization, then two strips: the network's
 * effect (with the linear head) in bp against the threshold for acting, and the ensemble minus the tuned rule in bp.
 */
export function chartForecast(hero, { width, height, thresholdBp, labels }) {
  const padL = 24;
  const padR = 64; // room for the last clock label, centred on the plot's right edge
  const padRLabel = 24; // the series labels still end near the edge
  const top = 10;
  const mainH = 150;
  const stripH = 78;
  const gap = 76;
  const s1Top = top + mainH + gap;
  const s2Top = s1Top + stripH + gap;
  const axisY = s2Top + stripH + 8;
  const X = timeScale(hero.t, padL, width - padR);
  const lo = Math.floor(Math.min(...hero.u, ...hero.q90.map((q) => Math.min(q, 1))) * 50) / 50;
  const Y = (u) => top + (1 - (Math.min(u, 1) - lo) / (1 - lo)) * mainH;
  const qPath = path(hero.t.map((t, i) => [X(t), Y(hero.q90[i])]));
  const uPath = path(hero.t.map((t, i) => [X(t), Y(hero.u[i])]));
  const bw = Math.max(2, (width - padL - padR) / hero.t.length - 3);
  const strip = (vals, y0, h, cls, idp, limit) => {
    const m = Math.max(limit ?? 0, ...vals.map(Math.abs), 1) * 1.08;
    const mid = y0 + h / 2;
    const S = (v) => (v / m) * (h / 2);
    const bars = vals
      .map((v, i) => {
        const hh = Math.max(1.5, Math.abs(S(v)));
        const y = v >= 0 ? mid - hh : mid;
        return `<rect id="${idp}-${i}" class="${cls}" x="${(X(hero.t[i]) - bw / 2).toFixed(1)}" y="${y.toFixed(1)}" width="${bw.toFixed(1)}" height="${hh.toFixed(1)}"/>`;
      })
      .join("");
    let lim = "";
    if (limit) {
      for (const sgn of [1, -1]) {
        const ly = mid - sgn * S(limit);
        lim += `<line class="limit" x1="${padL}" x2="${width - padR}" y1="${ly.toFixed(1)}" y2="${ly.toFixed(1)}"/>`;
      }
    }
    return `<line class="axis" x1="${padL}" x2="${width - padR}" y1="${mid}" y2="${mid}"/>${lim}${bars}`;
  };
  const svg =
    `<svg id="r5-svg" viewBox="0 0 ${width} ${height}" width="${width}" height="${height}" xmlns="http://www.w3.org/2000/svg">` +
    `<defs><clipPath id="r5-q-clip-path"><rect id="r5-q-clip" x="0" y="0" width="${width}" height="${height}"/></clipPath></defs>` +
    `<path d="${uPath}" class="u-line faint"/>` +
    `<path d="${qPath}" class="q-line" clip-path="url(#r5-q-clip-path)"/>` +
    // top left: the forecast can reach 1 at the window's end (a locked market), where a right-hand label would sit on it
    `<text id="r5-u-label" x="${padL + 8}" y="${top + 30}" class="series-label u">${esc(labels.u)}</text>` +
    `<line class="axis" x1="${padL}" x2="${width - padR}" y1="${top + mainH}" y2="${top + mainH}"/>` +
    `<g id="r5-s1">${strip(hero.netBp, s1Top, stripH, "bar net", "r5-net", thresholdBp)}</g>` +
    `<text id="r5-s1-label" x="${padL}" y="${s1Top - 46}" class="series-label net">${esc(labels.net)}</text>` +
    `<text id="r5-s1-limit" x="${width - padRLabel}" y="${s1Top - 10}" text-anchor="end" class="series-label limit-l">${esc(labels.threshold)}</text>` +
    `<g id="r5-s2">${strip(hero.ensMinusRuleBp, s2Top, stripH, "bar ens", "r5-ens")}</g>` +
    `<text id="r5-s2-label" x="${padL}" y="${s2Top - 14}" class="series-label ens">${esc(labels.ens)}</text>` +
    timeAxis(hero.t, X, axisY, "r5") +
    `</svg>`;
  return { svg, width, height };
}
