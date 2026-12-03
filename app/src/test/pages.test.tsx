// The pages rendered to static HTML (no browser, no RPC: effects do not run on the server). Covers the "not deployed"
// states, the hero slot's three states, the labels and the pre-registration page.

import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

import { renderToStaticMarkup } from "react-dom/server";
import { describe, expect, it } from "vitest";

import { buildSiteData, FILES, fsReader, REPO_DIR } from "../../scripts/build-data.ts";
import { castCommands, FrPanel, FrReadView, TierSentence, ttlMinutes } from "../components/FrPanel.tsx";
import { HeroSvg } from "../components/HeroChart.tsx";
import { Snapshot, Tally } from "../components/S02.tsx";
import { frMainPanel, miniFrPanel, s02Panel, statusRows } from "../lib/panels.ts";
import { PASS_MARK, s02Verdict } from "../lib/tally.ts";
import type { FrRead } from "../lib/fr.ts";
import type { SiteData } from "../lib/site-data.ts";
import { HeroSlot, HomePage, StatusTable } from "../pages/Home.tsx";
import { LivePage, O2Panel } from "../pages/Live.tsx";
import { PreregPage } from "../pages/Prereg.tsx";
import { syntheticHero } from "./synthetic.ts";

const real = buildSiteData({ builtAt: "2026-12-03T00:00:00.000Z" });
const disk = fsReader(REPO_DIR);
const deployed: SiteData = buildSiteData({
  builtAt: "2026-12-03T00:00:00.000Z",
  read: (rel) =>
    rel === FILES.mainReactive
      ? JSON.stringify({ frMain: "0x00000000000000000000000000000000000000f1" })
      : rel === FILES.miniLasna
        ? JSON.stringify({ frLab: "0x00000000000000000000000000000000000000ab" })
        : disk(rel),
});
const html = (el: React.ReactElement) => renderToStaticMarkup(el);
const text = (s: string) => s.replace(/<[^>]+>/g, " ").replace(/&#x27;|&#39;/g, "'").replace(/&quot;/g, '"').replace(/\s+/g, " ");

describe("not deployed", () => {
  it("FR-MAIN says not live yet and lists what will appear, with no numbers of its own", () => {
    const p = frMainPanel(real);
    expect(p.state).toBe("not-deployed");
    const out = html(<FrPanel data={real} panel={p} pendingSection="frmain-pending" introSection="frmain-intro" base="../" />);
    const t = text(out);
    expect(out).toContain('data-state="not-deployed"');
    expect(t).toContain("Not live yet");
    expect(t).toContain("Live (mainnet shadow)");
    for (const what of ["tier with its reason", "coverage", "TrainStep", "debt", "marginal effect", "verdict date", "cast call"]) {
      expect(t).toContain(what);
    }
    expect(t).toContain("NO_EVIDENCE is the expected state on calm markets");
    expect(out).not.toMatch(/\d+(\.\d+)?%/); // nothing that looks like a reading
  });

  it("the Mini says not live yet, names its window and labels itself an on-chain replay", () => {
    const p = miniFrPanel(real);
    expect(p.state).toBe("not-deployed");
    const t = text(html(<FrPanel data={real} panel={p} pendingSection="mini-pending" introSection="mini-intro" base="../" />));
    expect(t).toContain("Not live yet");
    expect(t).toContain("On-chain replay");
    expect(t).toContain("250–370");
    expect(t).toContain("no claims are drawn from it");
  });

  it("the live page renders both pending panels, the Mini's Base addresses and the S0.2 section", () => {
    const out = html(<LivePage data={real} />);
    const t = text(out);
    expect(out.match(/data-state="not-deployed"/g)).toHaveLength(2);
    expect(t).toContain("Not live yet");
    expect(t).toContain("0x6e35DB90d9B28381511Cd3FdcDCaF03b4A67bE03");
    expect(t).toContain("On-chain test");
    expect(s02Panel(real).state).toBe("live");
  });

  it("the home page's status rows say what is deployed", () => {
    const rows = statusRows(real);
    expect(rows.map((r) => [r.label, r.state])).toEqual([
      ["Live (mainnet shadow)", "pending"],
      ["On-chain replay", "partial"],
      ["On-chain test", "live"],
      ["Foundry", "done"],
      ["Twin", "done"],
    ]);
    const t = text(html(<StatusTable data={real} base="./" />));
    expect(t).toContain("Not deployed yet");
    expect(t).toContain("vault side on Base Sepolia is deployed");
  });
});

describe("deployed", () => {
  it("FR-MAIN reads Reactive mainnet and offers three cast commands without # comments or keys", () => {
    const p = frMainPanel(deployed);
    expect(p.state).toBe("deployed");
    if (p.state !== "deployed") return;
    expect(p.chain.id).toBe(1597);
    const out = html(<FrPanel data={deployed} panel={p} pendingSection="frmain-pending" introSection="frmain-intro" base="../" />);
    expect(out).toContain('data-state="deployed"');
    const cmds = castCommands(p.address, p.chain.rpc!);
    expect(cmds).toHaveLength(3);
    for (const c of cmds) {
      expect(c.cmd).not.toContain("#");
      expect(c.cmd).not.toMatch(/private-key|--account|PRIVATE_KEY/);
      expect(c.cmd).toContain("--rpc-url https://mainnet-rpc.rnk.dev");
      expect(out).toContain(c.cmd.replace(/"/g, "&quot;"));
    }
  });

  it("the Mini reads Lasna", () => {
    const p = miniFrPanel(deployed);
    expect(p.state === "deployed" && p.chain.id).toBe(5318007);
  });

  it("a read shows the published value min(lane, 1), the raw lane beside it, coverage with N and the verdict date", () => {
    const p = frMainPanel(deployed);
    if (p.state !== "deployed") throw new Error("deployed");
    const lockTs = Date.UTC(2026, 11, 4, 10, 0) / 1000;
    const read: FrRead = {
      headBlock: 11_200_000n,
      headTs: lockTs + 3600,
      mode: 0,
      kind: 0,
      H: 8,
      lastTick: 50,
      lastTickTs: lockTs + 3500,
      tier: 0,
      reason: 2,
      strikes: 0,
      holdUntil: 0,
      eMinQ24: 0n,
      coverageQ24: 15_099_494n,
      windowLabels: 512,
      windowCovered: 461,
      nLabels: 900,
      nDropped: 0,
      blocksDone: 9,
      lastQ90: 10n ** 18n,
      lastPubTs: lockTs + 3000,
      locked: true,
      lock: { block: 11_000_100n, ts: lockTs, tx: `0x${"11".repeat(32)}` },
      trainStep: { block: 11_199_990n, ts: lockTs + 3540, tx: `0x${"22".repeat(32)}`, tick: 49n, labels: 3 },
      trainLookback: 30_000,
      balance: 2_000n * 10n ** 18n,
      debt: 0n,
      markets: [
        {
          slot: 0,
          name: "M1",
          marketId: `0x${"b8".repeat(32)}`,
          ens: { published: 1, raw: 1.25, capped: true },
          cp1: { published: 0.97, raw: 0.97, capped: false },
          effect: { bp: -12.5, ensMatches: true, ensQ15: 40_960n, minusNetQ15: 32_768n },
          n: 100,
          covered: 90,
        },
      ],
      partial: [],
    };
    const t = text(html(<FrReadView data={deployed} panel={p} read={read} />));
    expect(t).toContain("CLOSED");
    expect(t).toContain("NO_EVIDENCE is the expected state on calm markets");
    expect(t).toContain("90.0%"); // 461 / 512
    expect(t).toContain("N = 512");
    expect(t).toContain("100.00%"); // published min(lane, 1)
    expect(t).toContain("(lane 125.0%)"); // the raw lane beside it
    expect(t).toContain("−12.5 bp");
    expect(t).toContain("60 s ago"); // last TrainStep
    expect(t).toContain("0 REACT");
    expect(t).toContain("2026-12-11 10:00 UTC"); // lock + 7 days
    expect(t).toContain("2026-12-04 10:00 UTC");
    expect(t).toContain("lockConfig : block 11,000,100");
  });

  it("every tier and reason the chain sets has its plain sentence, for either instance", () => {
    for (const instance of ["main", "mini"] as const) {
      for (const [tier, reason] of [
        [0, 1],
        [0, 2],
        [0, 4],
        [1, 0],
        [1, 6],
        [2, 5],
      ]) {
        const out = html(<TierSentence data={real} tier={tier} reason={reason} instance={instance} />);
        expect(out.length).toBeGreaterThan(40);
        expect(out).not.toContain("does not know");
      }
      expect(html(<TierSentence data={real} tier={9} reason={9} instance={instance} />)).toContain("does not know");
    }
  });

  it("gives FR-MAIN and the Mini their own sentences: FR-MAIN pokes nothing; the Mini's closed gate never pokes (J6-6)", () => {
    const MAIN = "FR-MAIN steers no vault and pokes nothing in any tier; its tier is a public record.";
    const MINI_CLOSED =
      "A closed gate never pokes; once the last forecast's wind-down expires (at most 15 minutes, TRIM only until then), the vault runs as the team designed it.";
    expect(ttlMinutes(real)).toBe("15"); // deploy/mini.json .fr.maxTtl = 900 s
    expect(real.mini.maxTtl).toBe(900);
    for (const [tier, reason] of [
      [0, 1],
      [0, 2],
      [0, 4],
      [1, 0],
      [1, 6],
      [2, 5],
      [9, 9],
    ]) {
      const main = text(html(<TierSentence data={real} tier={tier} reason={reason} instance="main" />));
      expect(main).toContain(MAIN);
      expect(main).not.toMatch(/poke the team's scheduler|wind-down|TRIM|the vault runs/);
      const mini = text(html(<TierSentence data={real} tier={tier} reason={reason} instance="mini" />));
      expect(mini).not.toContain("FR-MAIN");
      if (tier === 0) expect(mini).toContain(MINI_CLOSED);
      if (tier === 1 || tier === 2) expect(mini).toMatch(/may poke the team's scheduler/);
    }
    expect(frMainPanel(real).instance).toBe("main");
    expect(miniFrPanel(real).instance).toBe("mini");
    // FrReadView picks the set of the panel it is given.
    const lockTs = Date.UTC(2026, 11, 4, 10, 0) / 1000;
    const read: FrRead = {
      headBlock: 11_200_000n,
      headTs: lockTs + 3600,
      mode: 0,
      kind: 0,
      H: 8,
      lastTick: 50,
      lastTickTs: lockTs + 3500,
      tier: 0,
      reason: 4,
      strikes: 0,
      holdUntil: 0,
      eMinQ24: 0n,
      coverageQ24: 13_421_773n,
      windowLabels: 512,
      windowCovered: 410,
      nLabels: 900,
      nDropped: 0,
      blocksDone: 9,
      lastQ90: 10n ** 18n,
      lastPubTs: lockTs + 3000,
      locked: false,
      lock: null,
      trainStep: null,
      trainLookback: 30_000,
      balance: 10n ** 18n,
      debt: 0n,
      markets: [],
      partial: [],
    };
    const mainPanel = frMainPanel(deployed);
    const miniPanel = miniFrPanel(deployed);
    if (mainPanel.state !== "deployed" || miniPanel.state !== "deployed") throw new Error("deployed");
    const onMain = text(html(<FrReadView data={deployed} panel={mainPanel} read={read} />));
    expect(onMain).toContain(MAIN);
    expect(onMain).not.toContain(MINI_CLOSED);
    const onMini = text(html(<FrReadView data={deployed} panel={miniPanel} read={read} />));
    expect(onMini).toContain(MINI_CLOSED);
    expect(onMini).not.toContain(MAIN);
    expect(onMini).toContain("Closed: miscalibrated.");
  });
});

describe("the hero slot", () => {
  it("shows the pending panel and no chart while demo.json is absent", () => {
    const out = html(<HeroSlot data={real} base="./" />);
    expect(out).toContain('data-hero="pending"');
    expect(text(out)).toContain("Pending: make demo after the pre-registration freeze");
    expect(out).not.toContain("<svg");
  });

  it("lists the problems and draws nothing when demo.json holds no valid series", () => {
    const bad: SiteData = { ...real, demo: { file: FILES.demo, present: true, hero: null, problems: ["no `hero` object in demo.json"] } };
    const out = html(<HeroSlot data={bad} base="./" />);
    expect(out).toContain('data-hero="invalid"');
    expect(text(out)).toContain("no `hero` object in demo.json");
    expect(out).not.toContain("<svg viewBox");
  });

  it("draws the series from demo.json, with its label, legend and table view", () => {
    const good: SiteData = { ...real, demo: { file: FILES.demo, present: true, hero: syntheticHero(), problems: [] } };
    const out = html(<HeroSlot data={good} base="./" />);
    expect(out).toContain('data-hero="chart"');
    expect(out).toContain('role="img"');
    expect(out).toContain("Foundry");
    expect(text(out)).toContain("Table of every value (24 ticks)");
    expect(text(out)).toContain("threshold for acting");
  });

  it("keeps the drawing inside its frame at phone width", () => {
    const out = html(<HeroSvg hero={syntheticHero()} width={360} />);
    const [, w] = /viewBox="0 0 (\d+) /.exec(out)!;
    expect(Number(w)).toBe(360);
    for (const m of out.matchAll(/ x="(-?[\d.]+)"/g)) {
      expect(Number(m[1])).toBeGreaterThanOrEqual(0);
      expect(Number(m[1])).toBeLessThanOrEqual(360);
    }
  });
});

describe("whole pages", () => {
  it("the home page carries the two sentences, the labels and the README table", () => {
    const t = text(html(<HomePage data={real} />));
    expect(t).toContain("Foresight watches the supply runs");
    for (const l of ["Live (mainnet shadow)", "On-chain replay", "On-chain test", "Foundry", "Twin"]) expect(t).toContain(l);
    expect(t).toContain(real.readmeResults!.heading);
    expect(t).toContain("Does the ensemble?");
  });

  it("shows the fixed-point row's study label, not the Twin chip, and says why in the labels' text", () => {
    const out = html(<HomePage data={real} />);
    const row = /<tr>(?:(?!<\/tr>).)*fixed-point arithmetic reproduce(?:(?!<\/tr>).)*<\/tr>/s.exec(out)?.[0] ?? "";
    expect(row).toContain('data-label="study"');
    expect(row).not.toContain('data-label="twin"');
    expect(text(row)).toContain("S0.1e, chain-semantics recomputation");
    const t = text(out);
    expect(t).toContain("except the fixed-point row, a Python recomputation of the chain's arithmetic labelled by its study");
    expect(t).toContain("In the v1.2 design, five learners train or adapt inside");
  });

  it("the pre-registration page shows the frozen status (F1) with its sha256, every DECLARE hash and the warm-start label", () => {
    const t = text(html(<PreregPage data={real} />));
    expect(t).toContain("Status: frozen (F1)");
    expect(t).not.toContain("pending F1");
    expect(t).toContain(real.prereg.frozenSha256!);
    for (const d of real.declare) expect(t).toContain(d.sha256);
    expect(t).toContain("In-sample Foundry replay of the tuning set");
    expect(t).toContain(real.warmstart!.instances[0].stateHash);
    expect(t).toContain("post hoc");
  });

  it("links between pages relatively, so the site works from any folder", () => {
    const out = html(<HomePage data={real} />);
    expect(out).toContain('href="./live/"');
    expect(out).not.toContain("@@BASE@@");
    const live = html(<LivePage data={real} />);
    expect(live).toContain('href="../prereg/"');
  });
});

describe("on-chain tests (S0.2 and O2)", () => {
  /** Every transaction of O2's broadcast records, read-only: [function or "CREATE", hash]. */
  function o2Broadcast(): [string, string][] {
    const dir = join(REPO_DIR, "broadcast/00_SpikeTickContinue.s.sol/5318007");
    const out: [string, string][] = [];
    for (const f of readdirSync(dir).filter((n) => /^run-\d+\.json$/.test(n))) {
      const run = JSON.parse(readFileSync(join(dir, f), "utf8")) as { transactions: { hash: string; transactionType: string; function: string | null }[] };
      for (const t of run.transactions) out.push([t.transactionType === "CREATE" ? "CREATE" : String(t.function), t.hash]);
    }
    return out;
  }

  it("the S0.2 snapshot renders its verdict, pass, as ops/loops.ts wrote it into reports/s02-loops.json", () => {
    const snap = real.s02Snapshot!;
    expect(snap.verdict).toMatch(/^S0\.2: pass \(/);
    expect(snap.passMark).toBe(PASS_MARK);
    expect(s02Verdict(snap.loops, snap.passMark!)).toBe("pass");
    const out = html(<Snapshot data={real} snapshot={snap} />);
    expect(out).toContain('data-verdict="pass"');
    const t = text(out);
    expect(t).toContain("S0.2 verdict: pass");
    expect(t).toContain(`Pass (S0.2): ${snap.passMark} poked loops closed with a passing status`);
    expect(t).toContain(snap.verdict!);
    expect(t).toContain(`The pass mark is ${snap.passMark} of ${snap.passMark} poked loops (S0.2)`);
    expect(text(html(<LivePage data={real} />))).toContain("is over: the spike's scheduler is paused");
  });

  it("the verdict follows ops/loops.ts: failed on any failure, not yet while short or open", () => {
    const ok = { poke: 1, processed: 1, ack: 1, pass: true };
    const bad = { poke: 1, processed: 1, ack: 1, pass: false };
    const open = { poke: 1, pass: false };
    expect(s02Verdict(Array(10).fill(ok))).toBe("pass");
    expect(s02Verdict([...Array(10).fill(ok), bad])).toBe("failed");
    expect(s02Verdict([...Array(10).fill(ok), open])).toBe("not-yet");
    expect(s02Verdict(Array(9).fill(ok))).toBe("not-yet");
    const t = text(html(<Tally data={real} loops={Array(9).fill(ok)} mark={10} />));
    expect(t).toContain("S0.2 verdict: not yet");
  });

  it("the home page's on-chain test row gives S0.2's verdict and O2, with their labels", () => {
    const t = text(html(<StatusTable data={real} base="./" />));
    expect(t).toContain("Pass (S0.2):");
    expect(t).toContain("20 of 20 such deliveries over 10 cron ticks");
    expect(t).toContain("(On-chain test, O2)");
    expect(t).not.toContain("{{");
  });

  it("the live page shows O2 as a static, stopped record: its probe and its deploy and stop transactions", () => {
    const o2 = real.o2!;
    const out = html(<O2Panel data={real} base="../" />);
    expect(out).toContain('data-o2="stopped"');
    expect(out).toContain(`https://lasna.reactscan.net/address/${o2.probe}`);
    const txs = o2Broadcast();
    const create = txs.filter(([k]) => k === "CREATE");
    const stop = txs.filter(([k]) => k.startsWith("stop("));
    expect(create).toHaveLength(1);
    expect(stop).toHaveLength(1);
    for (const [, hash] of [...create, ...stop]) expect(out).toContain(`https://lasna.reactscan.net/tx/${hash}`);
    const t = text(out);
    expect(t).toContain("On-chain test");
    expect(t).toContain("20 of 20 deliveries arrived with the word intact");
    expect(t).toContain("(On-chain test, O2)");
    expect(t).toContain("This is a check of transport only; it says nothing about protection.");
    expect(t).toContain(o2.file);
    expect(html(<LivePage data={real} />)).toContain('id="o2"');
    expect(text(html(<O2Panel data={{ ...real, o2: null }} base="../" />))).toContain("No O2 probe record was found");
  });
});
