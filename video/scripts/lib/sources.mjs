// Every value the film shows or says, read from the repo's own files at build time. Nothing here is typed in by hand:
// a value that cannot be found, or that disagrees with its cross-check, stops the build.
//
//   n:ID     research/v12/prereg_numbers.json, the entry's `text` (as quoted)
//   kelp:KEY docs/spec.md section 2 (spec v1.1): the KelpDAO day's archive reads
//   spec:KEY docs/spec-v1.2.md section 11 (a value its wording quotes)
//   team:KEY the team repository at the commit this repo pins
//   mini:KEY the Mini on chain: reports/mini-onchain.json (P5, ops/mini_loops.ts), its numbers checked against their
//            entries in research/v12/prereg_numbers.json (P6), and the PreRegistry commit from the broadcast records
//            under broadcast/Commit.s.sol/5318007/ (read only)
//   demo:KEY the demo file given to the build (reports/demo/demo.json, or the synthetic fixture's until F1)
//   prereg:KEY the pre-registration freeze: reports/prereg/v1.2.sha256, the frozen file and the commit that froze it
// and, with no placeholder (checked, then said in words): reports/reproduce.json's run-1 verdict.

import { execFileSync, spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

const MONTHS = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
const WORDS = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"];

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

/** The hero market's short name ("L (wstETH/WETH 94.5)" -> "L"). */
const shortMarket = (m) => m.replace(/\s*\(.*$/, "").trim();

/**
 * The demo file (make demo's output, or the synthetic fixture's when passed): the hero series both charts draw, the
 * counts the 1:15 row quotes, and the window's opening tick and tier change (the on-chain gate's opening is checked
 * against them). docs/video.md's 1:15 row is the honest row: a demo file that lists a run whose plans differ stops the
 * build (that would need a new row in docs/video.md, not a film made from this script).
 */
export function readDemo(path) {
  const d = JSON.parse(readFileSync(path, "utf8"));
  const fixture = /fixture/i.test(`${d.sourceTape ?? ""} ${d.tape ?? ""}`) || /SYNTHETIC/.test(d.tape ?? "");
  const h = d.hero;
  if (!h || !Array.isArray(h.t) || !h.t.length) throw new Error(`${path}: no hero series`);
  for (const k of ["uPeak", "q90", "netBp", "ensMinusRuleBp"]) {
    if (!Array.isArray(h[k]) || h[k].length !== h.t.length) throw new Error(`${path}: hero.${k} missing or not ${h.t.length} long`);
  }
  const diffs = d.diffs ?? [];
  if (diffs.length) {
    throw new Error(
      `${path}: ${diffs.length} run(s) whose plans differ; docs/video.md's 1:15 row is the honest row (runs whose plans ` +
        "differ: 0), so this film cannot be built from this file until docs/video.md has a row for a differing run",
    );
  }
  const values = {
    "hero.market": h.market,
    "counts.runsB": String(d.counts?.runsB ?? ""),
    "counts.diffs": String(diffs.length),
    cmd: fixture ? "make demo-loop" : "make demo",
  };
  return {
    path,
    fixture,
    values,
    note: d.note,
    heroLabel: h.label,
    venue: h.venue,
    counts: { pokes: d.counts?.pokes ?? null, runsB: d.counts?.runsB ?? null, diffs: diffs.length },
    openingSourceTick: d.openingSourceTick ?? null,
    tierChanges: d.tierChanges ?? null,
    hero: {
      market: h.market,
      short: shortMarket(h.market),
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

/**
 * reports/reproduce.json, run 1 (make reproduce: the KelpDAO day replayed in Foundry with every arm). r6.verdict says,
 * in spec v1.2 section 11's words, "Foresight's vault does not win: it ties the tuned-rule arm on stuck time at more
 * idle"; each part is checked here and a part that does not hold stops the build: verdictBWins is false, the rival arm
 * is D (the tuned rule under the same gate; the arm numbers are test/e2e/helpers/LabStack.sol's ARM_* constants), B's
 * stuck seconds equal D's, and B's idle is above D's.
 */
export function readReproduce(repo) {
  const path = "reports/reproduce.json";
  const d = JSON.parse(readFileSync(join(repo, path), "utf8"));
  if (d.run !== 1) throw new Error(`${path}: run ${d.run}, not run 1 (the run with the verdict)`);
  if (typeof d.verdictBWins !== "boolean") throw new Error(`${path}: no verdictBWins`);
  if (d.verdictBWins) throw new Error(`${path}: verdictBWins is true; r6.verdict says B does not win`);
  const lab = readFileSync(join(repo, "test/e2e/helpers/LabStack.sol"), "utf8");
  const armOf = {};
  for (const m of lab.matchAll(/uint8 internal constant ARM_(\w+) = (\d+);/g)) armOf[Number(m[2])] = m[1];
  const rival = armOf[d.verdictRivalArm];
  if (rival !== "D") throw new Error(`${path}: the rival arm is ${rival ?? d.verdictRivalArm}, not D (the tuned-rule arm); r6.verdict cannot be said`);
  const arm = (x) => {
    const k = Object.keys(d.arms ?? {}).find((n) => n.startsWith(`${x} `));
    if (!k) throw new Error(`${path}: no arm ${x}`);
    return { key: k, ...d.arms[k] };
  };
  const B = arm("B");
  const D = arm("D");
  if (B.stuckSeconds !== D.stuckSeconds) throw new Error(`${path}: B ${B.stuckSeconds} s stuck, D ${D.stuckSeconds} s: not a tie; r6.verdict says "ties"`);
  if (!(B.idleBps > D.idleBps)) throw new Error(`${path}: B idle ${B.idleBps} bps is not above D's ${D.idleBps}; r6.verdict says "at more idle"`);
  return {
    path,
    tape: d.tape,
    checks: { verdictBWins: false, rival: `${D.key} (verdictRivalArm ${d.verdictRivalArm})`, stuckSeconds: [B.stuckSeconds, D.stuckSeconds], idleBps: [B.idleBps, D.idleBps] },
  };
}

/**
 * The pre-registration freeze (F1): the sha256 that reports/prereg/v1.2.sha256 records for the frozen file, checked
 * against the file as it is now and as the freeze commit holds it; the freeze commit is the one that added the sha256
 * file, and it must come before the commits that last wrote reports/reproduce.json and the demo file ("Pre-declared in
 * git before evaluation"). Read-only git.
 */
export function readPrereg(repo, demoPath) {
  const shaPath = "reports/prereg/v1.2.sha256";
  const line = readFileSync(join(repo, shaPath), "utf8").trim().split("\n")[0];
  const m = /^([0-9a-f]{64})\s+(\S+)$/.exec(line);
  if (!m) throw new Error(`${shaPath}: not "<sha256>  <file>"`);
  const [, sha, file] = m;
  const now = createHash("sha256").update(readFileSync(join(repo, file))).digest("hex");
  if (now !== sha) throw new Error(`${file} has changed since the freeze: sha256 ${now}, ${shaPath} records ${sha}`);
  const git = (...a) => execFileSync("git", ["-C", repo, ...a], { encoding: "utf8", maxBuffer: 64 << 20 });
  const commit = git("log", "-n1", "--diff-filter=A", "--format=%H", "--", shaPath).trim();
  if (!/^[0-9a-f]{40}$/.test(commit)) throw new Error(`git: no commit added ${shaPath}`);
  const atFreeze = createHash("sha256").update(execFileSync("git", ["-C", repo, "show", `${commit}:${file}`], { maxBuffer: 64 << 20 })).digest("hex");
  if (atFreeze !== sha) throw new Error(`${file} at the freeze commit ${commit.slice(0, 7)} has sha256 ${atFreeze}, not ${sha}`);
  const after = [];
  for (const p of ["reports/reproduce.json", demoPath]) {
    const c = git("log", "-n1", "--format=%H", "--", p).trim();
    if (!c) throw new Error(`git: ${p} is not committed; "before evaluation" cannot be checked`);
    const r = spawnSync("git", ["-C", repo, "merge-base", "--is-ancestor", commit, c]);
    if (r.status !== 0 || c === commit) throw new Error(`git: the freeze ${commit.slice(0, 7)} does not come before ${c.slice(0, 7)}, which last wrote ${p}`);
    after.push({ file: p, commit: c.slice(0, 7) });
  }
  return { path: shaPath, file, values: { commit: commit.slice(0, 7), commitFull: commit, sha256: sha }, after };
}

/**
 * The Mini on chain (2026-12-03): reports/mini-onchain.json, written by `npx tsx ops/mini_loops.ts` (P5) from Lasna and
 * Base Sepolia, read only. Beat two and the proof wall show what it records; every sentence the film says about it is
 * checked here, and every number the film shows from it is a `{n:onchain.*}` or `{n:mini.*}` entry of
 * research/v12/prereg_numbers.json (P6) that must agree with the record. A part that does not hold stops the build:
 *  - the trace check missed (r3.miss): on chain and in the Foundry rehearsal the event counts and hashes are P6's, not
 *    equal, and the first difference is tick 1's publish, whose time to live (the second word of PublishRequested's
 *    data) is P6's 648 against 640;
 *  - the gate opened (r3.3): the run's only tier change, CLOSED to CALIBRATED, at the source tick of the rehearsal's
 *    (the demo file's tier change, and P6's mini.tier_change_tick), its publish loop verified, the gate-open showcase
 *    loop's five legs in order (TapeTick, hop A, TierChanged with the publish, ForecastAck Stored, the ack with
 *    RRPokeSkipped);
 *  - its poke was held back because the team's scheduler had just run (r3.3): that skip is SKIP_MIN_GAP, Foresight's
 *    min-gap condition holds on RR-B's state read the block before, and RR-B's last run is a verified rebalance loop
 *    of vault B, Executed, whose showcase loop the film shows;
 *  - vault B ran on the team's own triggers and no poke reached its scheduler (r4.1): 3 verified loops of vault B, each
 *    started by a vault flow or the scheduler's cron, each observed by Foresight, with P6's ids, statuses and amounts;
 *    every skip is SKIP_MIN_GAP with the condition holding, and RRPoked never appears;
 *  - configuration locked on chain before the run (r8.1): the lock's block is P6's, before Foresight's first event of
 *    the run and before the tape opened; the frozen pre-registration's sha256 was committed to the PreRegistry (the
 *    broadcast record, receipt status 1) before the lock;
 *  - latency per chain: the publish loops' Base and Lasna block and second ranges are P6's.
 */
export function readMini(repo, { numbers, demo, prereg }) {
  const path = "reports/mini-onchain.json";
  const d = JSON.parse(readFileSync(join(repo, path), "utf8"));
  const fail = (m) => {
    throw new Error(`${path}: ${m}`);
  };
  const text = (id) => {
    const e = numbers.byId.get(id);
    if (!e || e.checked !== true || e.matches !== true) throw new Error(`research/v12/prereg_numbers.json: ${id} is missing or not checked and matching`);
    return String(e.text);
  };
  const num = (id) => Number(text(id).replace(/[,…]/g, ""));
  const agree = (id, got, what) => {
    const want = text(id);
    const same = typeof got === "number" ? num(id) === got : want.toLowerCase() === String(got).toLowerCase();
    if (!same) fail(`${what} is ${got}; prereg_numbers.json ${id} says ${want}`);
  };
  const hash = (h, what) => {
    if (!/^0x[0-9a-fA-F]{64}$/.test(h ?? "")) fail(`${what} is not a transaction hash`);
    return h;
  };
  if (!/^On-chain, Mini/.test(d.label ?? "")) fail(`label "${d.label}" is not the Mini's on-chain record`);

  // the trace check: missed
  const t = d.trace;
  const f = t?.foundry;
  if (!t || !f) fail("no trace or trace.foundry");
  if (f.equal !== false || t.traceHash.toLowerCase() === f.traceHash.toLowerCase()) fail("the trace check did not miss; r3.miss says it did");
  agree("onchain.trace.events", t.events, "trace.events");
  agree("mini.trace.events", f.events, "trace.foundry.events");
  agree("onchain.trace.hash", t.traceHash, "trace.traceHash");
  agree("mini.trace.hash", f.traceHash, "trace.foundry.traceHash");
  const fd = f.firstDifference;
  if (!(fd?.onchain?.event === "PublishRequested" && fd?.foundry?.event === "PublishRequested" && fd.foundry.tick === 1)) {
    fail("the first difference is not tick 1's PublishRequested; r3.missWhy says it is");
  }
  const word = (data, i) => Number(BigInt(`0x${data.slice(2 + 64 * i, 2 + 64 * (i + 1))}`));
  agree("onchain.trace.first_difference.index", fd.index, "firstDifference.index");
  agree("onchain.trace.first_difference.ttl", word(fd.onchain.data, 1), "the on-chain PublishRequested's ttl");
  agree("mini.trace.first_difference.ttl", word(fd.foundry.data, 1), "the rehearsal's PublishRequested's ttl");

  // the gate: the run's only tier change, at the rehearsal's source tick
  if (!(Array.isArray(d.gate) && d.gate.length === 1)) fail(`${d.gate?.length} tier changes; the film shows the run's only one`);
  const g = d.gate[0];
  if (!(g.from === "CLOSED" && g.to === "CALIBRATED")) fail(`the tier change is ${g.from} -> ${g.to}, not CLOSED -> CALIBRATED`);
  agree("onchain.gate.tick", g.tick, "gate[0].tick");
  agree("onchain.gate.block", g.block, "gate[0].block");
  agree("onchain.gate.publish_epoch", g.publishEpoch, "gate[0].publishEpoch");
  // FR tick k is source tick t0 + k, t0 the tape's first source tick (its label, "kelpdao-t<t0>-<t1>"; make demo's
  // openingSourceTick agrees); the rehearsal's opening is P6's mini.tier_change_tick and make demo's tier change
  const t0 = Number(/kelpdao-t(\d+)-\d+/.exec(d.tape?.opened?.label ?? "")?.[1]);
  if (!Number.isInteger(t0)) fail(`the tape's label "${d.tape?.opened?.label}" names no first source tick`);
  if (!demo.fixture && demo.openingSourceTick !== t0) throw new Error(`${demo.path}: openingSourceTick ${demo.openingSourceTick} is not the on-chain tape's first source tick ${t0}`);
  const sourceTick = t0 + g.tick;
  agree("onchain.gate.source_tick", sourceTick, "the on-chain opening's source tick");
  agree("mini.tier_change_tick", sourceTick, "the on-chain opening's source tick (the rehearsal's)");
  const rehearsal = demo.fixture ? [{ sourceTick: num("mini.tier_change_tick") }] : (demo.tierChanges ?? []).filter((c) => c.to === 1);
  if (!(rehearsal.length === 1 && rehearsal[0].sourceTick === sourceTick)) {
    throw new Error(`${demo.path}: the rehearsal's opening to CALIBRATED (${JSON.stringify(demo.tierChanges)}) is not at source tick ${sourceTick}, the on-chain one's; r3.3 says "at the same moment of the crunch"`);
  }

  // the gate-open publish loop, its five legs in order
  const pl = (d.publishLoops ?? []).find((l) => l.epoch === g.publishEpoch);
  if (!pl?.verified || !pl.triggers?.includes("TIER")) fail(`publish loop ${g.publishEpoch} is not verified or not a TIER publish`);
  const gs = (d.showcase ?? []).find((s) => s.kind === "publish" && s.legs?.[0]?.tx === pl.origin.tx);
  if (!gs || gs.legs.length !== 5) fail("no showcase loop for the gate-open publish with five legs");
  const [o, ha, hb, cb, ack] = gs.legs;
  const has = (leg, ev) => (leg.events ?? []).some((e) => e.startsWith(ev));
  const legOk =
    o.role === "origin" && o.chain === "Base Sepolia" && o.event === "TapeTick" && o.tickNo === g.tick &&
    ha.role.startsWith("reaction") && ha.chain === "Lasna" && has(ha, `Committed(${g.tick})`) &&
    hb.role.startsWith("publish") && hb.chain === "Lasna" && hb.tx === g.tx && has(hb, "TierChanged") && has(hb, `PublishRequested(${g.publishEpoch})`) &&
    cb.role === "callback" && cb.chain === "Base Sepolia" && cb.statusName === "Stored" && has(cb, "setForecast") &&
    ack.role === "ack" && ack.chain === "Lasna" && has(ack, `AckReceived(${g.publishEpoch})`) && has(ack, `RRPokeSkipped(${g.publishEpoch})`);
  if (!legOk) fail("the gate-open showcase loop's legs are not TapeTick, hop A, TierChanged with the publish, ForecastAck Stored, the ack with RRPokeSkipped");
  if (!(o.block < cb.block && ha.block < hb.block && hb.block < ack.block)) fail("the gate-open loop's legs are out of block order on a chain");

  // its poke, held back on the team scheduler's minimum gap, and the run that had just happened
  const skips = d.pokeSkips ?? [];
  agree("onchain.trace.count.RRPokeSkipped", skips.length, "pokeSkips");
  agree("onchain.trace.count.RRPokeSkipped", t.counts?.RRPokeSkipped ?? 0, "trace.counts.RRPokeSkipped");
  agree("onchain.trace.count.RRPoked", t.counts?.RRPoked ?? 0, "trace.counts.RRPoked");
  if (!skips.every((k) => k.reasonName === "SKIP_MIN_GAP" && k.minGapHolds === true)) fail("a poke was skipped for another reason than the team scheduler's minimum gap");
  skips.forEach((k, i) => {
    const r = k.rrB;
    if (!(r.failures === 0 && r.gapEndBlock === r.sentAt + r.minGapBlocks && r.blocksShort === r.gapEndBlock - k.block && k.block < r.gapEndBlock)) {
      fail(`pokeSkips[${i}]: the gap arithmetic does not hold (${JSON.stringify(r)})`);
    }
    agree(`onchain.skip.${i}.blocks_short`, r.blocksShort, `pokeSkips[${i}].rrB.blocksShort`);
    agree("onchain.skip.min_gap_blocks", r.minGapBlocks, `pokeSkips[${i}].rrB.minGapBlocks`);
  });
  const skip = skips.find((k) => k.epoch === g.publishEpoch);
  if (!skip || skip.tx !== ack.tx) fail("the gate-open publish's ack is not a skip");
  if (skips[0] !== skip) fail("the gate-open publish's skip is not the first; r3's note quotes onchain.skip.0");
  const runsB = (d.rebalanceLoops ?? []).filter((r) => r.arm === "B");
  const held = runsB.find((r) => r.requestId === skip.lastRun.requestId);
  if (!held?.verified || held.callback?.statusName !== "Executed") fail(`the run that held the poke back (${skip.lastRun.requestId}) is not a verified Executed loop of vault B`);
  if (!(held.request.block === skip.rrB.sentAt && held.request.block < skip.block)) fail("the run that held the poke back is not RR-B's last run before the skip");
  agree("onchain.run.B.930.request_id", held.requestId, "the run that held the poke back");
  agree("onchain.run.B.930.moved", held.callback.movedTokens, "its moved amount");
  const rs = (d.showcase ?? []).find((s) => s.kind === "rebalance" && s.legs?.some((l) => has(l, `RebalanceRequested(${held.requestId})`)));
  if (!rs || rs.legs.length !== 5) fail(`no showcase loop with five legs for request ${held.requestId}`);
  const [ro, rq, rc, ra, rob] = rs.legs;
  const runOk =
    ro.role === "origin" && ro.chain === "Base Sepolia" && ro.event === "vault Withdraw" && ro.tx === held.origin.tx &&
    rq.chain === "Lasna" && rq.tx === held.request.tx &&
    rc.role === "callback" && rc.chain === "Base Sepolia" && rc.statusName === "Executed" && rc.movedTokens === held.callback.movedTokens &&
    ra.role === "ack" && ra.chain === "Lasna" && has(ra, `AckReceived(${held.requestId}`) &&
    rob.role === "observed by FR-LAB" && rob.chain === "Lasna" && has(rob, `RebalanceObserved(${held.requestId})`);
  if (!runOk) fail(`the showcase loop of request ${held.requestId} is not withdrawal, request, RebalanceProcessed Executed, ack, Foresight's observation`);

  // vault B's runs: on the team's own triggers, each observed by Foresight, none from a poke
  if (!runsB.every((r) => r.verified && r.observed && /^(vault (Withdraw|Deposit)|Cron)/.test(r.trigger))) fail("a run of vault B is not verified, not observed or not on the team's own trigger");
  for (const [suffix, r] of runsB.map((r) => [r.requestId.slice(-3), r])) {
    agree(`onchain.run.B.${suffix}.request_id`, r.requestId, `vault B's run ${suffix}`);
    agree(`onchain.run.B.${suffix}.status`, r.callback.statusName, `vault B's run ${suffix} status`);
    if (r.callback.statusName === "Executed") agree(`onchain.run.B.${suffix}.moved_3dp`, Number(Number(r.callback.movedTokens).toFixed(3)), `vault B's run ${suffix} amount`);
    else if (r.callback.moved !== "0") fail(`vault B's run ${suffix} is a ${r.callback.statusName} that moved ${r.callback.moved}`);
  }
  agree("onchain.trace.count.RebalanceObserved", runsB.length, "vault B's runs");

  // the lock, before the run; the frozen pre-registration's sha256 committed to the PreRegistry before the lock
  const lock = d.lock;
  hash(lock?.tx, "lock.tx");
  agree("onchain.lock.block", lock.block, "lock.block");
  const firstEvent = Math.min(...(d.events ?? []).map((e) => e.block));
  if (!(lock.block < firstEvent)) fail(`the lock (block ${lock.block}) is not before Foresight's first event of the run (block ${firstEvent})`);
  if (!(Date.parse(lock.utc) < Date.parse(d.tape?.opened?.utc))) fail(`the lock (${lock.utc}) is not before the tape opened (${d.tape?.opened?.utc})`);
  if (!(d.tape?.closed?.hashMatches === true && /REPLAY of Ethereum mainnet/.test(d.tape?.opened?.label ?? "") && /NOT LIVE/.test(d.tape?.opened?.label ?? ""))) {
    fail("the tape is not a closed, matching REPLAY of Ethereum mainnet labelled NOT LIVE");
  }
  const registry = readRegistryCommit(repo, d.addresses?.registry, prereg.values.sha256);
  agree("onchain.o3.prereg_sha256", `0x${prereg.values.sha256}`, "the frozen pre-registration's sha256");
  if (!(registry.block < lock.block)) fail(`the PreRegistry commit (block ${registry.block}) is not before the lock (block ${lock.block})`);

  // latency, per chain: the publish loops' ranges
  const range = (k) => {
    const xs = (d.publishLoops ?? []).map((l) => k.split(".").reduce((a, x) => a?.[x], l.latency));
    if (xs.some((x) => !Number.isFinite(x))) fail(`a publish loop has no latency.${k}`);
    return [Math.min(...xs), Math.max(...xs)];
  };
  const lat = {
    "base.originToCallbackBlocks": range("base.originToCallbackBlocks"),
    "base.originToCallbackSec": range("base.originToCallbackSec"),
    "lasna.reactionToAckBlocks": range("lasna.reactionToAckBlocks"),
    "lasna.reactionToAckSec": range("lasna.reactionToAckSec"),
  };
  for (const [k, [lo, hi]] of Object.entries(lat)) {
    agree(`onchain.latency.publish.${k}.min`, lo, `the publish loops' ${k} minimum`);
    agree(`onchain.latency.publish.${k}.max`, hi, `the publish loops' ${k} maximum`);
  }
  // r8.latency writes the Lasna blocks as one number
  if (lat["lasna.reactionToAckBlocks"][0] !== lat["lasna.reactionToAckBlocks"][1]) fail("the Lasna block counts vary; r8.latency writes one");

  const legsOf = (legs) => legs.map((l) => ({ chain: l.chain, tx: hash(l.tx, `${l.role} tx`), block: l.block }));
  return {
    path,
    files: [path, registry.file, "research/v12/prereg_numbers.json"],
    values: { runsB: String(runsB.length) },
    gateLoop: legsOf(gs.legs),
    heldRun: legsOf(rs.legs),
    runsB: runsB.map((r) => ({ requestId: r.requestId, trigger: r.trigger, status: r.callback.statusName })),
    lock: { tx: lock.tx, block: lock.block },
    registry,
    checks: {
      trace: { events: [t.events, f.events], firstDifferenceTtl: [word(fd.onchain.data, 1), word(fd.foundry.data, 1)] },
      gate: { tick: g.tick, sourceTick, rehearsalSourceTick: rehearsal[0].sourceTick, epoch: g.publishEpoch },
      skips: skips.map((k) => ({ epoch: k.epoch, reason: k.reasonName, minGapHolds: k.minGapHolds, blocksShort: k.rrB.blocksShort })),
      heldRun: { requestId: held.requestId, status: held.callback.statusName, moved: held.callback.movedTokens, block: held.request.block, skipBlock: skip.block },
      runsB: runsB.map((r) => ({ requestId: r.requestId, trigger: r.trigger, status: r.callback.statusName, observed: Boolean(r.observed) })),
      rrPoked: t.counts?.RRPoked ?? 0,
      lock: { block: lock.block, firstEventBlock: firstEvent, lockUtc: lock.utc, tapeOpenedUtc: d.tape.opened.utc },
      registry: { tx: registry.tx, block: registry.block, file: registry.file },
      latency: lat,
    },
  };
}

/**
 * The PreRegistry commit of the frozen pre-registration's sha256 (O3): a successful `commit(bytes32,bytes32,string)` to
 * the registry whose second argument is that sha256, from the broadcast records under broadcast/Commit.s.sol/5318007/
 * (read only; the dry runs are skipped).
 */
function readRegistryCommit(repo, registry, sha256) {
  const dir = "broadcast/Commit.s.sol/5318007";
  if (!/^0x[0-9a-fA-F]{40}$/.test(registry ?? "")) throw new Error("reports/mini-onchain.json: no PreRegistry address");
  const runs = readdirSync(join(repo, dir)).filter((x) => /^run-\d+\.json$/.test(x)).sort();
  for (const file of runs) {
    const b = JSON.parse(readFileSync(join(repo, dir, file), "utf8"));
    for (const tx of b.transactions ?? []) {
      if (!(tx.transactionType === "CALL" && /^commit\(bytes32,bytes32,string\)$/.test(tx.function ?? ""))) continue;
      if ((tx.contractAddress ?? "").toLowerCase() !== registry.toLowerCase()) continue;
      if ((tx.arguments?.[1] ?? "").toLowerCase() !== `0x${sha256}`) continue;
      const rc = (b.receipts ?? []).find((r) => r.transactionHash === tx.hash);
      if (!rc || rc.status !== "0x1") continue;
      return { tx: tx.hash, block: parseInt(rc.blockNumber, 16), file: `${dir}/${file}` };
    }
  }
  throw new Error(`${dir}: no successful PreRegistry commit of the frozen pre-registration's sha256 ${sha256}`);
}
