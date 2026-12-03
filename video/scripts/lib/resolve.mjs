// Fills the {source:key} placeholders of script.md from the sources, and records where every value came from
// (reports/video/build/values.json; video/README.md lists the same map).

export function makeResolver({ numbers, kelp, spec, team, s02, o2, demo }) {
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
      case "s02": {
        if (!(key in s02.values)) throw new Error(`{s02:${key}}: unknown key`);
        return { value: s02.values[key], file: s02.path, at: key, label: "S0.2 (On-chain test)" };
      }
      case "o2": {
        if (!(key in o2.values)) throw new Error(`{o2:${key}}: unknown key`);
        return { value: o2.values[key], file: o2.files.join(", "), at: key, label: "O2 (On-chain test)" };
      }
      case "demo": {
        if (!(key in demo.values)) throw new Error(`{demo:${key}}: unknown key (the demo file may lack it: ${demo.path})`);
        return { value: demo.values[key], file: demo.path, at: key, label: demo.fixture ? "make demo-loop, Foundry (synthetic fixture)" : "make demo, Foundry" };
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
