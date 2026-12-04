// Fills the {source:key} placeholders of script.md from the sources, and records where every value came from
// (reports/video/build/values.json; video/README.md lists the same map).

export function makeResolver({ numbers, kelp, spec, team, mini, demo, prereg }) {
  const used = new Map();
  const lookup = (src, key) => {
    switch (src) {
      case "n": {
        const e = numbers.byId.get(key);
        if (!e) throw new Error(`{n:${key}}: no such id in ${numbers.path}`);
        if (!(e.checked === true && e.matches === true)) throw new Error(`{n:${key}}: entry is not checked and matching in ${numbers.path}`);
        return { value: e.text, file: numbers.path, at: `numbers[id=${key}].text`, label: e.study };
      }
      case "kelp": {
        if (!(key in kelp.values)) throw new Error(`{kelp:${key}}: unknown key`);
        return { value: kelp.values[key], file: kelp.path, at: "section 2 (KelpDAO table and text)", label: "spec v1.1 section 2, archive reads" };
      }
      case "spec": {
        if (!(key in spec.values)) throw new Error(`{spec:${key}}: unknown key`);
        return { value: spec.values[key], file: spec.path, at: "section 11", label: "spec v1.2 section 11" };
      }
      case "team": {
        if (!(key in team.values)) throw new Error(`{team:${key}}: unknown key`);
        return { value: team.values[key], file: team.path, at: key, label: "team code (pinned submodule)" };
      }
      case "mini": {
        if (!(key in mini.values)) throw new Error(`{mini:${key}}: unknown key`);
        return { value: mini.values[key], file: mini.files.join(", "), at: key, label: "On-chain replay (the Mini, 2026-12-03), no claims" };
      }
      case "demo": {
        if (!(key in demo.values)) throw new Error(`{demo:${key}}: unknown key (the demo file may lack it: ${demo.path})`);
        return { value: demo.values[key], file: demo.path, at: key, label: demo.fixture ? "make demo-loop, Foundry (synthetic fixture)" : "make demo, Foundry" };
      }
      case "prereg": {
        if (!(key in prereg.values)) throw new Error(`{prereg:${key}}: unknown key`);
        return { value: prereg.values[key], file: `${prereg.path}, ${prereg.file}, git`, at: key, label: "pre-registration freeze (F1), git" };
      }
      default:
        throw new Error(`unknown placeholder source "${src}"`);
    }
  };
  const fill = (text, where) =>
    text.replace(/\{([a-z0-9]+):([^}]+)\}/gi, (_, src, key) => {
      const r = lookup(src, key);
      const id = `${src}:${key}`;
      const prev = used.get(id);
      if (prev) prev.usedIn.add(where);
      else used.set(id, { ...r, usedIn: new Set([where]) });
      return r.value;
    });
  const manifest = () =>
    [...used.entries()].map(([id, r]) => ({ placeholder: `{${id}}`, value: r.value, file: r.file, at: r.at, label: r.label, usedIn: [...r.usedIn].sort() }));
  return { fill, manifest };
}

/** The spoken form of a resolved line: written forms replaced by the Spoken forms table (longest first). */
export function spokenForm(text, spoken) {
  let out = text;
  for (const { written, spoken: say } of [...spoken].sort((a, b) => b.written.length - a.written.length)) {
    const esc = written.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
    out = out.replace(new RegExp(`(?<![A-Za-z])${esc}(?![A-Za-z])`, "g"), say);
  }
  return out;
}
