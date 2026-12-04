// One Foresight reactive contract on the live page: FR-MAIN (Live, mainnet shadow) or the Mini's FR-LAB (On-chain
// replay). Not deployed: says so and lists what will appear. Deployed: reads the contract in the browser.

import { useCallback, useEffect, useState } from "react";

import { CAST_SIGS } from "../lib/abi.ts";
import { firstSection } from "../lib/content.ts";
import { lastPublishedQ90 } from "../lib/lanes.ts";
import { readFr, type FrRead } from "../lib/fr.ts";
import { bp, int, pct, shortHex, tokens } from "../lib/format.ts";
import { rpcError } from "../lib/rpc.ts";
import type { FrInstance, FrPanel as FrPanelState } from "../lib/panels.ts";
import type { ChainInfo, SiteData } from "../lib/site-data.ts";
import {
  eMin,
  instanceSentenceKeys,
  KIND_NAMES,
  MODE_NAMES,
  q24ToNumber,
  reasonName,
  sentenceKeys,
  tierName,
  windowCoverage,
} from "../lib/tier.ts";
import { formatAge, formatUtc, verdictStatus, FR_MAIN_WEI_PER_DAY } from "../lib/verdict.ts";
import { AddressLink, Command, LabelChip, Prose, TxLink } from "./common.tsx";
import { fill } from "../lib/content.ts";

type Load = { status: "idle" } | { status: "loading" } | { status: "error"; error: string } | { status: "ok"; read: FrRead; at: number };

export function castCommands(address: string, rpc: string): { caption: string; cmd: string }[] {
  return [
    { caption: "Tier with its reason", cmd: `cast call ${address} "${CAST_SIGS.tier}" --rpc-url ${rpc}` },
    { caption: "Coverage with N (the scoreboard)", cmd: `cast call ${address} "${CAST_SIGS.scores}" --rpc-url ${rpc}` },
    { caption: "The forecasts a tick would commit now, first market", cmd: `cast call ${address} "${CAST_SIGS.predictNow}" 0 --rpc-url ${rpc}` },
  ];
}

export function tierPill(tier: number): string {
  return tier === 0 ? "neutral" : tier === 1 ? "ok" : tier === 2 ? "ok" : "bad";
}

/** Minutes of FR-LAB's longest forecast validity in the Mini, for the wind-down sentence (deploy/mini.json). */
export function ttlMinutes(data: SiteData): string {
  return data.mini.maxTtl === null ? "{{ttlMinutes}}" : String(Math.round(data.mini.maxTtl / 60));
}

/**
 * The plain sentences for a tier and reason (src/content/tiers.md): the gate's state, the same for every instance, then
 * what it means for this instance (J6-6). FR-MAIN steers no vault and pokes nothing in any tier; the Mini's FR-LAB
 * pokes only while its gate is open, and after a downgrade its last forecast stays in force, TRIM only, until its TTL.
 */
export function TierSentence({ data, tier, reason, instance }: { data: SiteData; tier: number; reason: number; instance: FrInstance }) {
  const state = firstSection(data, "tiers", sentenceKeys(tier, reason));
  const own = firstSection(data, "tiers", instanceSentenceKeys(instance, tier, reason));
  if (!state && !own) return null;
  const html = [state, own].filter((h): h is string => h !== null).join("\n");
  return <div className="prose" data-instance={instance} dangerouslySetInnerHTML={{ __html: fill(html, { ttlMinutes: ttlMinutes(data) }) }} />;
}

export function FrPanel({
  data,
  panel,
  pendingSection,
  introSection,
  base,
}: {
  data: SiteData;
  panel: FrPanelState;
  pendingSection: string;
  introSection: string;
  base: string;
}) {
  if (panel.state === "not-deployed") {
    return (
      <div className="panel pending" data-state="not-deployed">
        <div className="panel-head">
          <LabelChip label={panel.label === "On-chain replay" ? "On-chain replay" : "Live (mainnet shadow)"} />
          <span className="pill pending">Not live yet</span>
        </div>
        <Prose
          data={data}
          page="live"
          name={pendingSection}
          base={base}
          vars={{ window: data.mini.window ? `${data.mini.window.fromTick}–${data.mini.window.toTick}` : "of the crunch window" }}
        />
      </div>
    );
  }
  return <FrLive data={data} panel={panel} introSection={introSection} base={base} />;
}

function FrLive({
  data,
  panel,
  introSection,
  base,
}: {
  data: SiteData;
  panel: Extract<FrPanelState, { state: "deployed" }>;
  introSection: string;
  base: string;
}) {
  const [load, setLoad] = useState<Load>({ status: "idle" });
  const run = useCallback(async () => {
    setLoad({ status: "loading" });
    try {
      const read = await readFr(panel.chain, panel.address, panel.hints);
      setLoad({ status: "ok", read, at: Date.now() });
    } catch (e) {
      setLoad({ status: "error", error: rpcError(e) });
    }
  }, [panel]);
  useEffect(() => {
    void run();
  }, [run]);

  return (
    <div className="panel" data-state="deployed">
      <div className="panel-head">
        <LabelChip label={panel.label === "On-chain replay" ? "On-chain replay" : "Live (mainnet shadow)"} />
        <AddressLink chain={panel.chain} address={panel.address} full />
        <span className="muted small">{panel.chain.name}</span>
        <button type="button" className="button" onClick={run} disabled={load.status === "loading"}>
          {load.status === "loading" ? "Reading…" : "Read again"}
        </button>
      </div>
      <Prose
        data={data}
        page="live"
        name={introSection}
        base={base}
        vars={{ window: data.mini.window ? `${data.mini.window.fromTick}–${data.mini.window.toTick}` : "of the crunch window" }}
      />
      {load.status === "loading" || load.status === "idle" ? <p className="progress">Reading {panel.chain.name}…</p> : null}
      {load.status === "error" ? <Prose data={data} page="live" name="rpc-error" vars={{ error: load.error }} className="notice error" /> : null}
      {load.status === "ok" ? <FrReadView data={data} panel={panel} read={load.read} /> : null}
      <div className="section">
        <Prose data={data} page="live" name="casts" />
        {castCommands(panel.address, panel.chain.rpc ?? "").map((c) => (
          <Command key={c.caption} caption={c.caption} cmd={c.cmd} />
        ))}
      </div>
    </div>
  );
}

export function FrReadView({
  data,
  panel,
  read,
}: {
  data: SiteData;
  panel: Extract<FrPanelState, { state: "deployed" }>;
  read: FrRead;
}) {
  const cov = windowCoverage(read.windowCovered, read.windowLabels);
  const e = eMin(read.eMinQ24);
  const train = read.trainStep;
  const chain = panel.chain;
  // lastQ90 packs one uint64 WAD per slot; slot 0 stands in when the markets could not be read
  const lastQ90s = (read.markets.length ? read.markets : [{ slot: 0, name: "M1" }]).map((m) => ({
    name: m.name,
    q: lastPublishedQ90(read.lastQ90, m.slot),
  }));
  const lookbackH = (read.trainLookback * (chain.key === "reactive" ? 0.79 : 1.09)) / 3600;
  return (
    <div className="section">
      <p className="muted small">
        Read at {chain.name} block {int(read.headBlock)} ({formatUtc(new Date(read.headTs * 1000))}). Mode{" "}
        {MODE_NAMES[read.mode] ?? read.mode}, scoreboard {KIND_NAMES[read.kind] ?? read.kind}, horizon {read.H} ticks; last
        tick {int(read.lastTick)}
        {read.lastTickTs ? `, ${formatAge(read.headTs - read.lastTickTs)} ago` : ""}.
      </p>
      <div className="tiles">
        <div className="tile" data-tile="tier">
          <span className="k">The gate</span>
          <span className="v">
            <span className={`pill ${tierPill(read.tier)}`}>{tierName(read.tier)}</span>{" "}
            <span className="small muted">{reasonName(read.reason)}</span>
          </span>
          <span className="d">
            tier {read.tier}, reason {read.reason}
            {read.strikes ? `, ${read.strikes} integrity strikes` : ""}
          </span>
        </div>
        <div className="tile" data-tile="coverage">
          <span className="k">Window coverage of the published forecast</span>
          <span className="v">{pct(cov.value)}</span>
          <span className="d">
            N = {int(cov.n)} scored outcomes in the window ({int(read.windowCovered)} covered); tier() reports{" "}
            {pct(q24ToNumber(read.coverageQ24))}. All scored: {int(read.nLabels)}, dropped {int(read.nDropped)}.
          </span>
        </div>
        <div className="tile" data-tile="train">
          <span className="k">Last training step (TrainStep)</span>
          <span className="v">{train ? `${formatAge(read.headTs - train.ts)} ago` : "none found"}</span>
          <span className="d">
            {train ? (
              <>
                tick {int(train.tick)}, {train.labels} labels, <TxLink chain={chain} tx={train.tx} />
              </>
            ) : (
              `none in the last ${int(read.trainLookback)} blocks (about ${lookbackH.toFixed(1)} h)`
            )}
          </span>
        </div>
        <div className="tile" data-tile="debt">
          <span className="k">Debt to the system contract</span>
          <span className="v">{tokens(read.debt, chain.token)}</span>
          <span className="d">
            {read.debt > 0n ? "In debt: reactions are stopped until it is covered. " : read.debt === 0n ? "No debt. " : ""}
            Balance {tokens(read.balance, chain.token)}.
          </span>
        </div>
        <div className="tile" data-tile="evidence">
          <span className="k">E-process against the tuned rule (second tier)</span>
          <span className="v">E = {e.E < 1e4 ? e.E.toFixed(2) : e.E.toExponential(2)}</span>
          <span className="d">ln min E = {e.lnE.toFixed(3)}, from tier().eMinQ24</span>
        </div>
        <div className="tile" data-tile="published">
          <span className="k">Last published q90</span>
          <span className="v">
            {read.lastPubTs
              ? lastQ90s.map((x, i) => (
                  <span key={x.name}>
                    {i ? " · " : ""}
                    {lastQ90s.length > 1 ? <span className="small muted">{x.name} </span> : null}
                    {pct(x.q, 2)}
                  </span>
                ))
              : "none yet"}
          </span>
          <span className="d">
            {read.lastPubTs ? `${formatAge(read.headTs - read.lastPubTs)} ago; ` : ""}already <code>min(lane, 1)</code> on chain
          </span>
        </div>
      </div>
      <TierSentence data={data} tier={read.tier} reason={read.reason} instance={panel.instance} />
      {panel.verdict ? <Verdict data={data} read={read} chain={chain} /> : null}
      <MarketsTable read={read} />
      <Prose data={data} page="live" name="lanes-note" />
      <Prose data={data} page="live" name="marginal-note" />
      {read.partial.length ? (
        <p className="notice small">Not read this time: {read.partial.join("; ")}.</p>
      ) : null}
    </div>
  );
}

export function MarketsTable({ read }: { read: FrRead }) {
  if (!read.markets.length) return <p className="muted">No active markets.</p>;
  return (
    <div className="table-scroll" tabIndex={0}>
      <table>
        <caption className="small muted" style={{ captionSide: "bottom", textAlign: "left", padding: "0.5rem 0.75rem" }}>
          From predictNow and slotState at the block above. The published value is <code>min(lane, 1)</code>.
        </caption>
        <thead>
          <tr>
            <th>Market</th>
            <th className="num">The ensemble, now (published)</th>
            <th className="num">The tuned rule, now</th>
            <th className="num">The network's marginal effect (with the linear head)</th>
            <th className="num">Coverage since start</th>
          </tr>
        </thead>
        <tbody>
          {read.markets.map((m) => (
            <tr key={m.slot}>
              <th scope="row">
                {m.name} <span className="mono small muted">{shortHex(m.marketId, 8, 4)}</span>
              </th>
              <td className="num">
                {pct(m.ens.published, 2)}
                {m.ens.capped ? <span className="small muted"> (lane {pct(m.ens.raw, 1)})</span> : null}
              </td>
              <td className="num">
                {pct(m.cp1.published, 2)}
                {m.cp1.capped ? <span className="small muted"> (lane {pct(m.cp1.raw, 1)})</span> : null}
              </td>
              <td className="num">
                {bp(m.effect.bp)}
                {!m.effect.ensMatches ? <span className="small muted"> (views moved between reads)</span> : null}
              </td>
              <td className="num">
                {pct(m.n ? m.covered / m.n : null)} <span className="small muted">N = {int(m.n)}</span>
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

function Verdict({ data, read, chain }: { data: SiteData; read: FrRead; chain: ChainInfo }) {
  if (read.locked && read.lock === "not-found") {
    return <Prose data={data} page="live" name="verdict-lock-missing" className="notice" />;
  }
  const lock = read.lock && read.lock !== "not-found" ? read.lock : null;
  const st = verdictStatus({
    deployed: true,
    locked: read.locked,
    lockTs: lock?.ts ?? null,
    nowTs: read.headTs,
    balanceWei: read.balance >= 0n ? read.balance : null,
    debtWei: read.debt >= 0n ? read.debt : null,
    weiPerDay: FR_MAIN_WEI_PER_DAY,
  });
  if (st.kind === "not-locked" || st.kind === "not-deployed") return <Prose data={data} page="live" name="verdict-not-locked" />;
  if (st.kind === "reached") return <Prose data={data} page="live" name="verdict-reached" vars={{ verdictDate: formatUtc(st.verdict) }} />;
  const runwayHtml =
    st.runwayEnd === null
      ? ""
      : (firstSection(data, "live", [st.fundedThrough ? "runway-ok" : "runway-short"]) ?? "")
          .replace(/<\/?p>/g, "")
          .trim();
  return (
    <>
      <VerdictPending data={data} runwayHtml={runwayHtml} st={st} lock={lock} />
      {lock ? (
        <p className="small muted">
          <code>lockConfig</code>: block {int(lock.block)}, <TxLink chain={chain} tx={lock.tx} />
        </p>
      ) : null}
    </>
  );
}

function VerdictPending({
  data,
  runwayHtml,
  st,
  lock,
}: {
  data: SiteData;
  runwayHtml: string;
  st: Extract<ReturnType<typeof verdictStatus>, { kind: "pending" }>;
  lock: { ts: number } | null;
}) {
  return (
    <Prose
      data={{ ...data, content: { ...data.content, live: { ...data.content.live, "verdict-pending-filled": (data.content.live["verdict-pending"] ?? "").replace("{{runway}}", runwayHtml) } } }}
      page="live"
      name="verdict-pending-filled"
      vars={{
        verdictDate: formatUtc(st.verdict),
        lockDate: lock ? formatUtc(new Date(lock.ts * 1000)) : "",
        runwayEnd: st.runwayEnd ? formatUtc(st.runwayEnd) : "",
      }}
    />
  );
}
