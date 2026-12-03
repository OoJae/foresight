// The voice track: one WAV per voice line, either generated with macOS `say` (the draft) or taken from a folder of
// recorded takes named by line id (r1.1.wav, r1.2.m4a, ...). Durations are measured with ffprobe; the schedule and the
// captions are built from them, so a re-recorded take retimes the film with no code change.

import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync } from "node:fs";
import { join } from "node:path";

export const DEFAULT_VOICE = "Daniel (English (UK))";
const TAKE_EXT = [".wav", ".aiff", ".aif", ".m4a", ".mp3", ".flac"];

export function probeDuration(file) {
  const out = execFileSync("ffprobe", ["-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", file], { encoding: "utf8" });
  const d = Number(out.trim());
  if (!Number.isFinite(d) || d <= 0) throw new Error(`ffprobe: no duration for ${file}`);
  return d;
}

/** 48 kHz mono PCM, leading and trailing silence trimmed (say leaves a little; recorded takes often more). */
function toWav(input, output) {
  const trim =
    "silenceremove=start_periods=1:start_threshold=-50dB:start_silence=0.05," +
    "areverse,silenceremove=start_periods=1:start_threshold=-50dB:start_silence=0.08,areverse";
  execFileSync("ffmpeg", ["-y", "-v", "error", "-i", input, "-af", trim, "-ar", "48000", "-ac", "1", "-c:a", "pcm_s16le", output]);
}

/**
 * Makes every line's WAV in outDir. `rateFor(line)` gives the say rate (words per minute) for generated lines.
 * Returns [{id, file, duration, origin}].
 */
export function makeVoice(lines, { outDir, voice = DEFAULT_VOICE, voiceDir = null, rateFor }) {
  mkdirSync(outDir, { recursive: true });
  return lines.map((l) => {
    const wav = join(outDir, `${l.id}.wav`);
    let origin;
    const take = voiceDir ? TAKE_EXT.map((e) => join(voiceDir, `${l.id}${e}`)).find((p) => existsSync(p)) : null;
    if (take) {
      toWav(take, wav);
      origin = `take ${take}`;
    } else {
      if (process.platform !== "darwin") throw new Error(`no recorded take for ${l.id} and macOS say is unavailable`);
      const aiff = join(outDir, `${l.id}.aiff`);
      const rate = rateFor(l);
      execFileSync("say", ["-v", voice, "-r", String(rate), "-o", aiff, l.spoken]);
      toWav(aiff, wav);
      origin = `say -v "${voice}" -r ${rate}`;
    }
    return { id: l.id, file: wav, duration: probeDuration(wav), origin };
  });
}
