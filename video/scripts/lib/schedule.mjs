// The film's clock. The voice is the clock: each row of script.md starts at its target time (docs/video.md) or, when
// the row before it runs long, just after that row's voice; a beat's voice never runs into the next beat, and the last
// line ends with time left for the title. Captions are cut from each line at its clauses and timed by spoken length.

export const FILM_SECONDS = 173; // 2:53 with the recorded voiceover (docs/video.md planned 2:50)
export const BEATS = { one: 0, two: 41, three: 92 };
const LEAD = 0.45; // a row's picture changes this long before its voice starts
const LINE_GAP = 0.32; // pause between two lines of one row
const ROW_GAP = 0.45; // pause after a row's voice before the next row's picture
const BEAT_MARGIN = 0.6; // a beat's voice ends at least this long before the next beat
const END_HOLD = 3.0; // the title holds this long after the last line

/** Places every line. `dur` maps line id to seconds. Returns {rows, lines, overflow} (overflow > 0 means it does not fit). */
export function place(rows, lines, dur) {
  const beatOrder = Object.keys(BEATS);
  const beatEnd = (beat) => {
    const i = beatOrder.indexOf(beat);
    return i + 1 < beatOrder.length ? BEATS[beatOrder[i + 1]] : FILM_SECONDS - END_HOLD + BEAT_MARGIN;
  };
  const outRows = [];
  const outLines = [];
  let prevEnd = 0;
  let overflow = 0;
  const overflowByBeat = {};
  for (const r of rows) {
    const start = Math.max(r.target, outRows.length ? prevEnd + ROW_GAP : 0);
    let t = start + LEAD;
    const mine = lines.filter((l) => l.row === r.id);
    const placed = [];
    for (const l of mine) {
      const d = dur[l.id];
      placed.push({ ...l, start: t, end: t + d });
      t += d + LINE_GAP;
    }
    const end = placed.length ? placed[placed.length - 1].end : start + LEAD;
    const over = end - (beatEnd(r.beat) - BEAT_MARGIN);
    overflowByBeat[r.beat] = Math.max(overflowByBeat[r.beat] ?? -Infinity, over);
    overflow = Math.max(overflow, over);
    outRows.push({ id: r.id, beat: r.beat, target: r.target, start, voiceEnd: end });
    outLines.push(...placed);
    prevEnd = end;
  }
  outRows.forEach((r, i) => (r.end = i + 1 < outRows.length ? outRows[i + 1].start : FILM_SECONDS));
  return { rows: outRows, lines: outLines, overflow, overflowByBeat };
}

/** Rough spoken weight of a written chunk: letters, plus more for digits (numbers are said in words). */
function weight(s) {
  let w = 0;
  for (const ch of s) {
    if (/[0-9]/.test(ch)) w += 3.2;
    else if (/[A-Za-z]/.test(ch)) w += 1;
    else if (/[,;:.]/.test(ch)) w += 2.5;
    else if (ch === " ") w += 0.6;
  }
  return Math.max(w, 1);
}

const MAX_WORDS = 10;

// a long clause is cut before one of these words when one sits near the even cut, so a group never ends mid-phrase
// ("… more idle" / "than the team's bot", not "… point more" / "idle than …")
const CUT_BEFORE = new Set(["than", "and", "as", "at", "by", "with", "that", "because", "but", "from", "while", "without", "over", "against"]);

/** Cuts a line into caption groups at clause marks, then at about MAX_WORDS words. */
export function cutCaption(text) {
  // clause marks are a comma, semicolon, colon or full stop followed by a space (never the comma inside 25,133)
  const clauses = text.split(/(?<=[,;:.])\s+/).map((s) => s.trim()).filter(Boolean);
  const groups = [];
  for (const c of clauses) {
    const words = c.split(/\s+/);
    if (words.length <= MAX_WORDS) groups.push(words);
    else {
      const n = Math.ceil(words.length / MAX_WORDS);
      let from = 0;
      for (let k = 1; k < n; k++) {
        const even = Math.round((k * words.length) / n);
        const near = [0, 1, -1, 2, -2, 3, -3]
          .map((o) => even + o)
          .find(
            (i) =>
              i - from >= 3 &&
              words.length - i >= 3 &&
              i - from <= MAX_WORDS + 2 &&
              words.length - i <= (n - k) * (MAX_WORDS + 2) &&
              CUT_BEFORE.has(words[i].toLowerCase()),
          );
        const cut = near ?? even;
        groups.push(words.slice(from, cut));
        from = cut;
      }
      groups.push(words.slice(from));
    }
  }
  // fold a one- or two-word scrap into its neighbour (before, or after when it opens the line)
  for (let i = 0; i < groups.length; i++) {
    if (groups.length > 1 && groups[i].length <= 2) {
      if (i > 0 && groups[i - 1].length + groups[i].length <= MAX_WORDS + 3) {
        groups[i - 1] = groups[i - 1].concat(groups[i]);
        groups.splice(i, 1);
        i--;
      } else if (i + 1 < groups.length && groups[i + 1].length + groups[i].length <= MAX_WORDS + 3) {
        groups[i + 1] = groups[i].concat(groups[i + 1]);
        groups.splice(i, 1);
        i--;
      }
    }
  }
  return groups.map((g) => g.join(" "));
}

/**
 * Caption groups with times: spread over each line by spoken weight. A line's last caption bridges the short pause to
 * the next line of the same row; the last line of a row clears its caption when its voice ends, so no caption is held
 * over a scene's fade-out or the next scene's fade-in.
 */
export function captions(placedLines) {
  const out = [];
  placedLines.forEach((l, li) => {
    const parts = cutCaption(l.text);
    const ws = parts.map(weight);
    const total = ws.reduce((a, b) => a + b, 0);
    let t = l.start;
    parts.forEach((p, i) => {
      const d = ((l.end - l.start) * ws[i]) / total;
      out.push({ line: l.id, text: p, start: t, end: t + d });
      t += d;
    });
    const next = placedLines[li + 1];
    const last = out[out.length - 1];
    last.end = next && next.row === l.row ? Math.min(next.start, l.end + 0.9) : l.end;
  });
  for (let i = 0; i + 1 < out.length; i++) out[i].end = Math.min(out[i].end, out[i + 1].start);
  return out.map((c, i) => ({ id: `cap-${i}`, ...c, start: round(c.start), end: round(c.end) }));
}

export const round = (x) => Math.round(x * 1000) / 1000;
