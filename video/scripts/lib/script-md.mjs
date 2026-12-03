// Reads video/script.md: its Markdown tables (Rows, Voice, Spoken forms, On screen) into plain objects.
// The file is the only place the film's words live; the composition gets them through the build's film.json.

import { readFileSync } from "node:fs";

/** Splits one Markdown table row into trimmed cells (no cell in script.md holds a pipe). */
function cells(line) {
  const inner = line.trim().replace(/^\|/, "").replace(/\|$/, "");
  return inner.split("|").map((c) => c.trim());
}

/** The tables under each "## Heading", as arrays of row objects keyed by the header cells. */
export function tablesBySection(text) {
  const out = {};
  let section = null;
  let header = null;
  let sawSeparator = false;
  for (const raw of text.split(/\r?\n/)) {
    const line = raw.trimEnd();
    const h = /^##\s+(.+)$/.exec(line);
    if (h) {
      section = h[1].trim();
      header = null;
      continue;
    }
    if (!section) continue;
    if (!line.trim().startsWith("|")) {
      header = null;
      sawSeparator = false;
      continue;
    }
    const row = cells(line);
    if (!header) {
      header = row;
      sawSeparator = false;
      continue;
    }
    if (!sawSeparator) {
      if (row.every((c) => /^:?-{3,}:?$/.test(c))) {
        sawSeparator = true;
        continue;
      }
      throw new Error(`script.md: table under "${section}" has no separator row after its header`);
    }
    const obj = {};
    header.forEach((k, i) => (obj[k] = row[i] ?? ""));
    (out[section] ??= []).push(obj);
  }
  return out;
}

/** "1:35" -> 95 */
export function clock(s) {
  const m = /^(\d+):(\d{2})$/.exec(s.trim());
  if (!m) throw new Error(`script.md: bad time "${s}" (want m:ss)`);
  return Number(m[1]) * 60 + Number(m[2]);
}

export function readScript(path) {
  const text = readFileSync(path, "utf8");
  const t = tablesBySection(text);
  for (const need of ["Rows", "Voice", "Spoken forms", "On screen"]) {
    if (!t[need]?.length) throw new Error(`script.md: no "## ${need}" table`);
  }
  const rows = t["Rows"].map((r) => ({ id: r.Row, beat: r.Beat, target: clock(r.Target), shot: r["Shot (docs/video.md)"] }));
  const rowIds = new Set(rows.map((r) => r.id));
  const lines = t["Voice"].map((r) => {
    if (!rowIds.has(r.Row)) throw new Error(`script.md: voice line ${r.Line} names unknown row ${r.Row}`);
    return { id: r.Line, row: r.Row, variant: r.Variant || null, text: r.Voice, source: r.Source };
  });
  const spoken = t["Spoken forms"].map((r) => ({ written: r.Written, spoken: r.Spoken }));
  const screen = {};
  for (const r of t["On screen"]) {
    if (screen[r.Key] !== undefined) throw new Error(`script.md: on-screen key ${r.Key} appears twice`);
    screen[r.Key] = { text: r.Text, source: r.Source };
  }
  return { text, rows, lines, spoken, screen };
}
