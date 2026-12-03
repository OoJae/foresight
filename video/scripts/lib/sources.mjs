// Every value the film shows or says, read from the repo's own files at build time. Nothing here is typed in by hand:
// a value that cannot be found, or that disagrees with its cross-check, stops the build.
//
//   n:ID     research/v12/prereg_numbers.json, the entry's `text` (as quoted)
//   kelp:KEY docs/spec.md section 2 (spec v1.1): the KelpDAO day's archive reads
//   spec:KEY docs/spec-v1.2.md section 11 (a value its wording quotes)
//   team:KEY the team repository at the commit this repo pins
//   s02:KEY  reports/s02-loops.json (S0.2, the nested poke's transport check)
//   o2:KEY   O2, the split tick's transport check: reports/deployments/spike-o2.json (the probe), its broadcast records
//            under broadcast/00_SpikeTickContinue.s.sol/5318007/ (the deploy and stop transactions and the tick count)
//            and the probe's counters as docs/operations.md section 0 records them (read on Lasna)
//   demo:KEY the demo file given to the build (reports/demo/demo.json, or the synthetic fixture's until F1)

import { execFileSync } from "node:child_process";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

const MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
const WORDS = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"];

const wei = (s) => Number(BigInt(s) / 10n ** 12n) / 1e6; // WETH, to 6 decimals

/** Fixed decimals with a real minus sign. */
export function fmt(x, d) {
  const s = Math.abs(x).toFixed(d);
  return (x < 0 && Number(s) !== 0 ? "−" : "") + s;
}

function parseClock(s) {
  const [h, m, sec] = s.split(":").map(Number);
  return h * 3600 + m * 60 + sec;
}

/** docs/spec.md section 2: the day, the table of markets reaching 99%, and the supply run. */
export function readKelp(repo) {
  const path = join(repo, "docs/spec.md");
  const text = readFileSync(path, "utf8");
  const sec = text.split(/\n## /).find((s) => s.startsWith("2. Problem"));
  if (!sec) throw new Error("docs/spec.md: no section 2");
  const day = /\*\*KelpDAO, (\d{4})-(\d{2})-(\d{2}) UTC/.exec(sec);
  if (!day) throw new Error("docs/spec.md section 2: no KelpDAO date line");
  const head = /\| Market \| Reached ≥(\d+)% \|/.exec(sec);
  if (!head) throw new Error("docs/spec.md section 2: no 'Reached ≥N%' table");
  const rows = [];
  for (const line of sec.split("\n")) {
    const m = /^\| ([^|]+?) \| (\d{2}:\d{2}:\d{2})[^|]*\|$/.exec(line.trim());
    if (m) rows.push({ market: m[1].trim(), time: m[2] });
  }
  if (rows.length < 2) throw new Error("docs/spec.md section 2: the 99% table has fewer than two rows");
  const run = /a ([\d,]+) ETH supply run by curator vaults/.exec(sec);
  if (!run) throw new Error("docs/spec.md section 2: no 'N ETH supply run by curator vaults'");
  const morpho = rows.filter((r) => !/^Aave/.test(r.market));
  const first = rows[0];
  const last = rows[rows.length - 1];
  const span = parseClock(last.time) - parseClock(first.time);
  const date = `${Number(day[3])} ${MONTHS[Number(day[2]) - 1]} ${day[1]}`;
  return {
    path: "docs/spec.md",
    values: {
      date,
      isoDate: `${day[1]}-${day[2]}-${day[3]}`,
      threshold: `${head[1]}%`,
      firstMarket: first.market.replace(/\s*\(.*$/, ""),
      firstTime: first.time,
      lastTime: last.time,
      span: `${Math.floor(span / 60)} min ${span % 60} s`,
      morphoCountWord: WORDS[morpho.length] ?? String(morpho.length),
      marketCountWord: WORDS[rows.length] ?? String(rows.length),
      supplyRunEth: run[1],
    },
    rows,
  };
}

/** spec v1.2 section 11: the material threshold its "What the AI changes" wording quotes. */
export function readSpec(repo) {
  const path = join(repo, "docs/spec-v1.2.md");
  const text = readFileSync(path, "utf8");
  const s11 = text.split(/\n## /).find((s) => s.startsWith("11. Claims policy"));
  if (!s11) throw new Error("docs/spec-v1.2.md: no section 11");
  const m = /against a (\d+(?:\.\d+)?) pp threshold for acting/.exec(s11);
  if (!m) throw new Error("docs/spec-v1.2.md section 11: no 'against a N pp threshold for acting'");
  return { path: "docs/spec-v1.2.md", values: { materialPp: m[1] } };
}

/** The team repository: the pinned commit (the superproject's gitlink) and design decision D9's text. */
export function readTeam(repo) {
  const sub = "lib/morpho-vault-v2-reallocation";
  let commit;
  try {
    const ls = execFileSync("git", ["-C", repo, "ls-tree", "HEAD", sub], { encoding: "utf8" });
    commit = /commit ([0-9a-f]{40})/.exec(ls)?.[1];
  } catch {
    commit = undefined;
  }
  if (!commit) throw new Error(`could not read the pinned commit of ${sub} (git ls-tree HEAD ${sub})`);
  const arch = join(repo, sub, "docs/architecture.md");
  if (!existsSync(arch)) throw new Error(`${sub}/docs/architecture.md missing: run git submodule update --init`);
  const text = readFileSync(arch, "utf8");
  const m = /^- D9\. ([\s\S]*?)\n- D10\./m.exec(text);
  if (!m) throw new Error(`${sub}/docs/architecture.md: no "- D9." entry`);
  const d9 = m[1]
    .replace(/\s*\n\s*/g, " ")
    .replace(/\*\*/g, "")
    .replace(/`/g, "")
    .trim();
  return { path: `${sub}/docs/architecture.md`, values: { commit: commit.slice(0, 7), commitFull: commit, d9 } };
}

/** research/v12/prereg_numbers.json, by id. */
export function readNumbers(path) {
  const d = JSON.parse(readFileSync(path, "utf8"));
  const byId = new Map(d.numbers.map((n) => [n.id, n]));
  return { path, byId };
}

/** reports/s02-loops.json: the transport check's loops and tally. */
export function readS02(path) {
  const d = JSON.parse(readFileSync(path, "utf8"));
  const loops = d.loops.map((l) => ({
    n: l.n,
    outcome: l.outcome,
    pass: l.pass,
    ping: l.ping?.tx ?? null,
    poke: l.poke?.tx ?? null,
    processed: l.processed?.tx ?? null,
    ack: l.ack?.tx ?? null,
    skip: l.skip?.tx ?? null,
  }));
  const first = loops.find((l) => l.pass && l.ping && l.poke && l.processed && l.ack);
  if (!first) throw new Error(`${path}: no loop with all four transactions`);
  // the verdict's word ("S0.2: pass (10 passing, 10 needed)." -> "pass"), checked against the tally and the pass mark
  const result = /^S0\.2: ([a-z][a-z ]*?) \(/.exec(d.verdict)?.[1];
  if (!result) throw new Error(`${path}: verdict "${d.verdict}" is not "S0.2: WORD (...)"`);
  if ((result === "pass") !== (d.tally.passed >= d.passMark && d.tally.failed === 0)) {
    throw new Error(`${path}: verdict "${result}" disagrees with the tally (${d.tally.passed} passed, ${d.tally.failed} failed, pass mark ${d.passMark})`);
  }
  if (loops.length !== d.tally.pings) throw new Error(`${path}: ${loops.length} loops listed, tally says ${d.tally.pings} pings`);
  return {
    path,
    values: {
      verdict: d.verdict.replace(/\.$/, ""),
      result,
      pings: String(d.tally.pings),
      passed: String(d.tally.passed),
      poked: String(d.tally.poked),
      skipped: String(d.tally.skipped),
      failed: String(d.tally.failed),
      passMark: String(d.passMark),
      "loop1.n": first.n,
    },
    loops,
    first,
  };
}

/**
 * O2, the split tick's transport check on Lasna. The probe comes from reports/deployments/spike-o2.json; its deploy
 * (CREATE TickContinueProbe at that address, with the tick count as its second constructor argument) and its stop
 * (stop(...) on it) from the broadcast records, both with a successful receipt; the probe's `received` and `bad`
 * counters as docs/operations.md section 0 records them, read on Lasna, with the probe's address beside them. The pass
 * rule of script/00_SpikeTickContinue.s.sol is checked here: received == 2 x ticks and bad == 0.
 */
export function readO2(repo) {
  const depPath = "reports/deployments/spike-o2.json";
  const probe = JSON.parse(readFileSync(join(repo, depPath), "utf8")).probe;
  if (!/^0x[0-9a-fA-F]{40}$/.test(probe ?? "")) throw new Error(`${depPath}: no probe address`);
  const dir = "broadcast/00_SpikeTickContinue.s.sol/5318007";
  const runs = readdirSync(join(repo, dir)).filter((f) => /^run-\d+\.json$/.test(f)).sort();
  if (!runs.length) throw new Error(`${dir}: no run-*.json broadcast records`);
  const same = (a) => (a ?? "").toLowerCase() === probe.toLowerCase();
  let deploy = null;
  let stop = null;
  for (const f of runs) {
    const d = JSON.parse(readFileSync(join(repo, dir, f), "utf8"));
    for (const t of d.transactions ?? []) {
      const rc = (d.receipts ?? []).find((r) => r.transactionHash === t.hash);
      if (!rc || rc.status !== "0x1") continue;
      const at = { tx: t.hash, block: parseInt(rc.blockNumber, 16), file: `${dir}/${f}` };
      if (t.transactionType === "CREATE" && t.contractName === "TickContinueProbe" && same(t.contractAddress)) {
        deploy = { ...at, ticks: Number(t.arguments?.[1]) };
      }
      if (t.transactionType === "CALL" && same(t.contractAddress) && /^stop\(/.test(t.function ?? "")) stop = at;
    }
  }
  if (!deploy) throw new Error(`${dir}: no successful CREATE of TickContinueProbe at ${probe}`);
  if (!stop) throw new Error(`${dir}: no successful stop(...) call on ${probe}`);
  if (!(Number.isInteger(deploy.ticks) && deploy.ticks > 0)) throw new Error(`${deploy.file}: the deploy's tick count is not a positive integer`);
  if (!(stop.block > deploy.block)) throw new Error(`${dir}: the stop (block ${stop.block}) is not after the deploy (block ${deploy.block})`);
  const opsPath = "docs/operations.md";
  const ops = readFileSync(join(repo, opsPath), "utf8");
  const sec0 = ops.split(/\n## /).find((s) => s.startsWith("0.")) ?? "";
  const m = /`received` = (\d+),\s+`bad` = (\d+)/.exec(sec0);
  if (!m) throw new Error(`${opsPath} section 0: no "\`received\` = N, \`bad\` = N" record of O2's probe`);
  if (!sec0.includes(probe)) throw new Error(`${opsPath} section 0: the O2 record does not name the probe ${probe}`);
  const received = Number(m[1]);
  const bad = Number(m[2]);
  if (received !== 2 * deploy.ticks || bad !== 0) {
    throw new Error(`O2: ${opsPath} records received ${received}, bad ${bad}; the probe's pass rule wants ${2 * deploy.ticks} and 0 (${deploy.ticks} ticks)`);
  }
  return {
    path: depPath,
    files: [depPath, deploy.file, stop.file, `${opsPath} section 0`],
    values: { received: String(received), expected: String(2 * deploy.ticks), ticks: String(deploy.ticks), bad: String(bad) },
    probe,
    deploy,
    stop,
  };
}

/** The hero market's short name ("L (wstETH/WETH 94.5)" -> "L"). */
const shortMarket = (m) => m.replace(/\s*\(.*$/, "").trim();

/**
 * The demo file: the whole loop's five events, the hero series and the first run whose plans differ, with the market
 * the voice line names. "Locked" is checked on the data: the market is the hero market and its utilization reached the
 * spec's 99% (docs/spec.md section 2's threshold) at some tick. A differing run that cannot be checked stops the build.
 */
export function readDemo(path, lockThreshold) {
  const d = JSON.parse(readFileSync(path, "utf8"));
  const fixture = /fixture/i.test(`${d.sourceTape ?? ""} ${d.tape ?? ""}`) || /SYNTHETIC/.test(d.tape ?? "");
  const h = d.hero;
  if (!h || !Array.isArray(h.t) || !h.t.length) throw new Error(`${path}: no hero series`);
  for (const k of ["uPeak", "q90", "netBp", "ensMinusRuleBp"]) {
    if (!Array.isArray(h[k]) || h[k].length !== h.t.length) throw new Error(`${path}: hero.${k} missing or not ${h.t.length} long`);
  }
  const links = d.wholeLoop?.links ?? [];
  const order = ["TierChanged", "setForecast", "ForecastAck", "RRPoked", "RebalanceProcessed"];
  const chain = order.map((e) => {
    const l = links.find((x) => x.event === e);
    if (!l) throw new Error(`${path}: wholeLoop has no ${e} link`);
    return { event: e, hash: l.logHash, emitter: l.emitter };
  });
  const heroShort = shortMarket(h.market);
  const lockedAt = h.uPeak.findIndex((u) => u >= lockThreshold);
  let diff = null;
  const diffs = d.diffs ?? [];
  for (const r of diffs) {
    const m = r.markets
      .map((x) => ({ ...x, held: wei(x.botAllocatedWei) - wei(x.foresightAllocatedWei) }))
      .filter((x) => x.held > 0 && x.market === heroShort && lockedAt >= 0)
      .sort((a, b) => b.held - a.held)[0];
    if (m) {
      diff = { run: r, market: m };
      break;
    }
  }
  if (diffs.length && !diff) {
    throw new Error(
      `${path}: ${diffs.length} differing run(s), but none moves money into the hero market (${heroShort}) while its ` +
        `utilization is on record as reaching ${lockThreshold}; the r4 line "into a market that locked" cannot be checked. ` +
        "Pass --row honest only if the demo file's diffs are wrong; otherwise extend sources.mjs to the other markets.",
    );
  }
  const values = {
    "hero.market": h.market,
    "counts.runsB": String(d.counts?.runsB ?? ""),
    "counts.diffs": String(diffs.length),
    cmd: fixture ? "make demo-loop" : "make demo",
  };
  let diffView = null;
  if (diff) {
    const r = diff.run;
    const wb = BigInt(r.withdrawableBotWei);
    const wf = BigInt(r.withdrawableForesightWei);
    values["diff.withdrawableCompare"] =
      wf > wb ? "more under Foresight's plan than under the bot's" : wf === wb ? "the same under both plans" : "less under Foresight's plan than under the bot's";
    values["diff.botWeth"] = fmtWeth(wei(diff.market.botAllocatedWei), 0);
    values["diff.withdrawableBot"] = fmtWeth(wei(r.withdrawableBotWei), 2);
    values["diff.withdrawableForesight"] = fmtWeth(wei(r.withdrawableForesightWei), 2);
    diffView = {
      t: r.t,
      sourceTick: r.sourceTick,
      by: r.by,
      status: r.status,
      market: diff.market.market,
      markets: r.markets.map((x) => ({
        market: x.market,
        q90: fmt(x.q90, 3),
        bot: plan(x.botAllocatedWei, x.botDeallocatedWei),
        foresight: plan(x.foresightAllocatedWei, x.foresightDeallocatedWei),
        highlight: x.market === diff.market.market,
      })),
    };
  }
  return {
    path,
    fixture,
    variant: diffs.length ? "diff" : "honest",
    values,
    note: d.note,
    heroLabel: h.label,
    venue: h.venue,
    chain,
    chainHash: d.wholeLoop?.chain ?? null,
    loop: { sourceTick: d.wholeLoop?.sourceTick, requestId: d.wholeLoop?.requestId },
    diff: diffView,
    hero: {
      market: h.market,
      short: heroShort,
      t: h.t,
      u: h.uPeak,
      q90: h.q90,
      netBp: h.netBp,
      ensMinusRuleBp: h.ensMinusRuleBp,
      gate: h.gate ?? [],
      runs: h.runs ?? [],
      withdrawals: h.withdrawals ?? [],
      markers: h.markers ?? [],
    },
  };
}

function fmtWeth(x, d) {
  return x.toLocaleString("en-US", { minimumFractionDigits: d, maximumFractionDigits: d });
}

function plan(allocWei, deallocWei) {
  const a = wei(allocWei);
  const r = wei(deallocWei);
  if (a > 0 && r > 0) return `+${fmtWeth(a, 2)} / −${fmtWeth(r, 2)}`;
  if (a > 0) return `+${fmtWeth(a, 2)}`;
  if (r > 0) return `−${fmtWeth(r, 2)}`;
  return "0";
}
