// The pages rendered to static HTML (no browser, no RPC: effects do not run on the server). Covers the "not deployed"
// states, the hero slot's three states, the labels and the pre-registration page.

import { readdirSync, readFileSync } from "node:fs";
import { join } from "node:path";

import { renderToStaticMarkup } from "react-dom/server";
import { describe, expect, it } from "vitest";

import { buildSiteData, FILES, fsReader, REPO_DIR } from "../../scripts/build-data.ts";
import { castCommands, FrPanel, FrReadView, TierSentence, ttlMinutes } from "../components/FrPanel.tsx";
import { heroLayout, HeroSvg, labelWidth, placeMarkers, svgLegendPlaces } from "../components/HeroChart.tsx";
import { MiniRunSection, shownLoops } from "../components/MiniRun.tsx";
import { Snapshot, Tally } from "../components/S02.tsx";
import { checkLegs, judgeReceipt, tallyChecks } from "../lib/minirun.ts";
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

  it("the Mini before its Lasna side existed said not live yet, named its window and labelled itself an on-chain replay", () => {
    const before = buildSiteData({
      builtAt: "2026-12-03T00:00:00.000Z",
      read: (rel) => (rel === FILES.miniLasna || rel === FILES.miniOnchain ? null : disk(rel)),
    });
    const p = miniFrPanel(before);
    expect(p.state).toBe("not-deployed");
    const t = text(html(<FrPanel data={before} panel={p} pendingSection="mini-pending" introSection="mini-intro" base="../" />));
    expect(t).toContain("Not live yet");
    expect(t).toContain("On-chain replay");
    expect(t).toContain("250–370");
    expect(t).toContain("no claims are drawn from it");
    expect(t).toContain("the run waits for its funding");
    expect(statusRows(before)[1]).toEqual({ label: "On-chain replay", key: "status-mini-base", state: "partial" });
  });

  it("the live page: FR-MAIN pending, the Mini's run over (never called live), the Mini's Base addresses and the S0.2 section", () => {
    const out = html(<LivePage data={real} />);
    const t = text(out);
    expect(out.match(/data-state="not-deployed"/g)).toHaveLength(1); // FR-MAIN only
    expect(out).toContain('data-state="ran"');
    expect(t).toContain("Not live yet"); // FR-MAIN's panel
    expect(t).toContain("0x6e35DB90d9B28381511Cd3FdcDCaF03b4A67bE03");
    expect(t).toContain("On-chain test");
    expect(s02Panel(real).state).toBe("live");
    // The Mini's FR-LAB panel reads Lasna at the recorded lock, and says the run is over.
    const p = miniFrPanel(real);
    expect(p.state === "deployed" && p.hints.lockBlock).toBe(9_870_744);
    expect(t).toContain("so this panel is not live: it reads FR-LAB on Lasna now");
  });

  it("the home page's status rows say what is deployed and what ran", () => {
    const rows = statusRows(real);
    expect(rows.map((r) => [r.label, r.state])).toEqual([
      ["Live (mainnet shadow)", "pending"],
      ["On-chain replay", "ran"],
      ["On-chain test", "live"],
      ["Foundry", "done"],
      ["Twin", "done"],
    ]);
    const out = html(<StatusTable data={real} base="./" />);
    const t = text(out);
    expect(t).toContain("Not deployed yet");
    expect(t).toContain("ran on chain; over");
    expect(t).toContain("Ran on Lasna and Base Sepolia on 2026-12-03: a REPLAY of the KelpDAO crunch window, not live; no claims are drawn from it.");
    // Misses first in the row: the trace miss before the loops that passed.
    expect(t.indexOf("Missed first: its trace did not equal the Foundry rehearsal's (949 against 951 events)")).toBeGreaterThan(0);
    expect(t.indexOf("Missed first")).toBeLessThan(t.indexOf("Every publish loop (11 of 11)"));
    expect(t).not.toMatch(/wait for (?:the pre-registration freeze|their funding)/);
    expect(t).toMatch(/At commit 0318e8b ?, after the pre-registration was frozen \( ?eedcf1e ?\)/);
    // The S0.2 count is plain text once: its apostrophe is not escaped twice.
    expect(out).toContain("SpikePoker's own gate");
    expect(out).not.toMatch(/&amp;#(39|x27);/);
  });
});

describe("the Mini's run (On-chain replay; reports/mini-onchain.json)", () => {
  const run = real.mini.run!;

  it("puts the trace miss first, then what ran, the loops, the gate, the held-back pokes and vault B's runs", () => {
    const out = html(<MiniRunSection data={real} run={run} base="../" />);
    const t = text(out);
    expect(out).toContain('data-label="replay"');
    expect(t).toContain("REPLAY, not live; no claims");
    expect(t).not.toMatch(/\blive now\b|\bLive \(mainnet shadow\)/);
    const order = [
      "Missed first: the trace check (O4).",
      "949 events on chain (trace hash 0x0c7a1cbe…fe85 ) against the rehearsal's 951 ( 0xa0246e73…fa78 )",
      "The Mini replayed the KelpDAO crunch window",
      "11 of 11 publish loops and 6 of 6 rebalance loops pass every check",
      "The gate opened on chain",
      "Foresight's pokes were held back.",
      "Vault B's runs",
    ].map((s) => t.indexOf(s));
    for (const i of order) expect(i).toBeGreaterThan(0);
    expect([...order].sort((a, b) => a - b)).toEqual(order);
    expect(t).toContain("Lasna block 9,883,180, 21:17:11 UTC; a window coverage of 0.879");
    expect(t).toContain("across 398 bank crunches it was open at the onset 41.5% of the time, less than on ordinary ticks (63%");
    expect(t).toContain("With its gate open, 3 of Foresight's publishes were material");
    expect(t).toContain("from 19:13 to 21:54 UTC: 122 ticks and 679 frames");
    expect(t).toContain("the tape's hash and schedule both matched the ones it opened with");
  });

  it("links every transaction of the three loops, in order, and of the skips and the runs", () => {
    const out = html(<MiniRunSection data={real} run={run} base="../" />);
    const loops = shownLoops(run);
    expect(loops.map((l) => l.kind)).toEqual(["publish", "publish", "rebalance"]);
    expect(loops[1].legs.some((g) => g.events.includes("TierChanged"))).toBe(true);
    expect(loops[0]).toBe(run.showcase[0]);
    let at = -1;
    for (const g of loops.flatMap((l) => l.legs)) {
      const url = `${g.chainId === 5318007 ? "https://lasna.reactscan.net" : "https://sepolia.basescan.org"}/tx/${g.tx}`;
      const i = out.indexOf(url, at + 1);
      expect(i, `${g.role} ${g.tx}`).toBeGreaterThan(at);
      at = i;
    }
    for (const k of run.pokeSkips) expect(out).toContain(`https://lasna.reactscan.net/tx/${k.tx}`);
    for (const r of run.runsB) {
      expect(out).toContain(`https://lasna.reactscan.net/tx/${r.requestTx}`);
      expect(out).toContain(`https://sepolia.basescan.org/tx/${r.callbackTx}`);
    }
    expect(text(out)).toContain("9.673");
    expect(text(out)).toContain("9.234");
    expect(out).toContain(`https://lasna.reactscan.net/tx/${run.lock.tx}`);
    // Before the browser's check runs (no effects on the server), every row says so; nothing claims a read.
    expect(out.match(/not read yet/g)).toHaveLength(loops.flatMap((l) => l.legs).length);
  });

  it("checks each transaction on its own chain, read-only, and reports what does not match the record", async () => {
    const legs = [
      { tx: `0x${"aa".repeat(32)}`, chainId: 5318007, block: 10 },
      { tx: `0x${"bb".repeat(32)}`, chainId: 84532, block: 20 },
      { tx: `0x${"cc".repeat(32)}`, chainId: 84532, block: 30 },
      { tx: `0x${"dd".repeat(32)}`, chainId: 84532, block: 40 },
      { tx: `0x${"aa".repeat(32)}`, chainId: 5318007, block: 10 }, // the same transaction twice is read once
    ] as const;
    const calls: string[] = [];
    const receipts: Record<string, unknown> = {
      [legs[0].tx]: { status: "0x1", blockNumber: "0xa" },
      [legs[1].tx]: { status: "0x0", blockNumber: "0x14" },
      [legs[2].tx]: { status: "0x1", blockNumber: "0x1f" },
      [legs[3].tx]: null,
    };
    const rpc = async (method: string, params: unknown[]) => {
      calls.push(method);
      return receipts[params[0] as string];
    };
    const checks = await checkLegs([...legs], { 5318007: rpc, 84532: rpc });
    expect(calls).toEqual(Array(4).fill("eth_getTransactionReceipt"));
    expect([...checks.values()].map((c) => c.state)).toEqual(["ok", "reverted", "other-block", "not-found"]);
    expect(tallyChecks(checks)).toEqual({ ok: 1, total: 4 });
    expect(judgeReceipt(legs[0], undefined).state).toBe("not-found");
    const noRpc = await checkLegs([legs[0]], {});
    expect(noRpc.get(legs[0].tx)!.state).toBe("not-found");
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
  it("shows the pending panel and no chart when demo.json is absent", () => {
    const none = buildSiteData({ builtAt: "2026-12-03T00:00:00.000Z", read: (rel) => (rel === FILES.demo ? null : disk(rel)) });
    const out = html(<HeroSlot data={none} base="./" />);
    expect(out).toContain('data-hero="pending"');
    expect(text(out)).toContain("Pending: reports/demo/demo.json was not found when this site was built; make demo writes it.");
    expect(out).not.toContain("<svg");
  });

  it("draws make demo's committed series (step 5, 0318e8b) with its Foundry label and no-claims caption", () => {
    expect(real.demo.hero).not.toBeNull();
    const out = html(<HeroSlot data={real} base="./" />);
    expect(out).toContain('data-hero="chart"');
    expect(out).toContain('data-label="foundry"');
    const t = text(out);
    expect(t).toContain("REPLAY, no claims: KelpDAO ticks 250-370");
    expect(t).toContain("no claims are drawn from it");
    expect(t).toContain(`Table of every value (${real.demo.hero!.t.length} ticks)`);
    expect(out).not.toMatch(/\.\. Utilization/); // the label's own full stop is not doubled in the aria-label
  });

  it("lays the named moments' labels out without overlap and wraps the standalone legend", () => {
    const xs = [700, 720, 760];
    const labels = ["gate CLOSED -> CALIBRATED", "Aave WETH at 99%", "L at 99%"];
    const places = placeMarkers(xs, labels, 48, 944);
    const spans = places.map((p, i) => (p.anchor === "start" ? [p.x, p.x + labelWidth(labels[i])] : [p.x - labelWidth(labels[i]), p.x]));
    for (let i = 0; i < places.length; i++) {
      for (let j = i + 1; j < places.length; j++) {
        if (places[i].row === places[j].row) expect(spans[i][1] <= spans[j][0] || spans[j][1] <= spans[i][0], `${i} ${j}`).toBe(true);
      }
    }
    expect(new Set(places.map((p) => p.row)).size).toBe(3); // these three are too close for one row
    const late = placeMarkers([940], ["L at 99%"], 48, 944)[0];
    expect(late.anchor).toBe("end"); // flipped left of its line at the right edge
    const wide = svgLegendPlaces("L (wstETH/WETH 94.5)", 944);
    const narrow = svgLegendPlaces("L (wstETH/WETH 94.5)", 344);
    expect(narrow.rows).toBeGreaterThan(wide.rows);
    for (const [set, maxX] of [
      [wide, 944],
      [narrow, 344],
    ] as const) {
      for (const p of set.items) {
        expect(p.x).toBeGreaterThanOrEqual(48);
        if (p.x > 48) expect(p.x + 24 + labelWidth(p.label), p.label).toBeLessThanOrEqual(maxX); // only a row's first item may run over
      }
    }
    const svg = html(<HeroSvg hero={real.demo.hero!} width={960} legend />);
    const [, h] = /viewBox="0 0 960 (\d+)"/.exec(svg)!;
    expect(Number(h)).toBe(heroLayout(960, svgLegendPlaces(real.demo.hero!.market, 944).rows).height);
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
  it("the home page gives the pre-registered verdict first, labelled Foundry, with the gate's bank onset rate", () => {
    const out = html(<HomePage data={real} />);
    const t = text(out);
    const verdict = "By our pre-declared rule, Foresight's vault does not win: it ties the tuned-rule arm on stuck time at more idle.";
    expect(t).toContain(verdict);
    expect(t.indexOf(verdict)).toBeLessThan(t.indexOf("What we found, in our simulations"));
    expect(t.indexOf(verdict)).toBeLessThan(t.indexOf("The KelpDAO crunch, replayed"));
    const panel = /<div class="panel" data-verdict="replay">(?:(?!<\/div><\/div>).)*/s.exec(out)?.[0] ?? "";
    expect(panel).toContain('data-label="foundry"');
    expect(t).toContain("Both fixed-point checks of the chain's arithmetic missed their tolerances.");
    expect(t).toContain("across 398 bank crunches it was open at the onset 41.5% of the time, less than on ordinary ticks (63%");
    expect(t).toContain("never evidence for a claim");
  });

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
    expect(t).toMatch(/Status: frozen \(F1, commit eedcf1e ?\)/);
    expect(t).not.toContain("pending F1");
    expect(t).toMatch(/reported row by row, misses first, in the results ?; the misses are published as missed/);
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
