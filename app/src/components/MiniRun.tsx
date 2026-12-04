// The Mini's run on the live page (On-chain replay): its recorded result, misses first, then three of its loops with
// every transaction linked and looked up on its own chain in the browser (read-only), the gate's opening, the pokes
// that were held back and vault B's runs. The run is over, so nothing here is called live.

import { useCallback, useEffect, useMemo, useState } from "react";

import { int, shortHex } from "../lib/format.ts";
import { checkLegs, rpcFor, tallyChecks, type LegCheck, type Rpc } from "../lib/minirun.ts";
import { rpcError } from "../lib/rpc.ts";
import type { ChainInfo, MiniRun, MiniRunLoop, SiteData } from "../lib/site-data.ts";
import { AddressLink, LabelChip, Prose, TxLink } from "./common.tsx";

/** The three loops the page shows, in this order: the first publish, the gate's opening, vault B's first run. */
export function shownLoops(run: MiniRun): MiniRunLoop[] {
  const publish = run.showcase.filter((l) => l.kind === "publish");
  const gate = publish.find((l) => l.legs.some((g) => g.events.includes("TierChanged")));
  const first = publish[0];
  const rebalance = run.showcase.find((l) => l.kind === "rebalance");
  return [first, gate, rebalance].filter((l, i, a): l is MiniRunLoop => !!l && a.indexOf(l) === i);
}

/** A loop's title on the page: what it shows, in plain words. */
export function loopTitle(l: MiniRunLoop): string {
  if (l.kind === "rebalance") return "Vault B rebalances: the team's scheduler, on a depositor's withdrawal";
  if (l.legs.some((g) => g.events.includes("TierChanged"))) return "The gate opens on chain: Foresight's publish, its poke held back";
  return "Foresight's first publish, the gate closed";
}

const ROLE_NAMES: Record<string, string> = {
  origin: "Origin",
  "reaction (hop A)": "Foresight's reaction",
  "publish (hop B)": "Foresight's publish",
  reaction: "The team scheduler's request",
  callback: "Callback",
  ack: "Acknowledgement",
  "observed by FR-LAB": "Foresight observes the run",
};

const STATE_TEXT: Record<LegCheck["state"], [string, string]> = {
  ok: ["ok", "as recorded"],
  reverted: ["bad", "reverted"],
  "other-block": ["bad", "in another block"],
  "not-found": ["pending", "not found"],
};

/** The recorder's trigger names in plain words. */
export function plainTrigger(t: string): string {
  if (/withdraw/i.test(t)) return "a depositor's withdrawal";
  if (/cron/i.test(t)) return "its own cron (heartbeat or timeout)";
  return t;
}

type Load = { status: "loading"; done: number; total: number } | { status: "error"; error: string } | { status: "ok"; checks: Map<string, LegCheck> };

export function MiniRunSection({ data, run, base }: { data: SiteData; run: MiniRun; base: string }) {
  const chains = useMemo(() => ({ base: data.chains.baseSepolia, lasna: data.chains.lasna }), [data.chains]);
  const loops = useMemo(() => shownLoops(run), [run]);
  const [load, setLoad] = useState<Load>({ status: "loading", done: 0, total: 1 });
  const check = useCallback(async () => {
    setLoad({ status: "loading", done: 0, total: 1 });
    try {
      const rpcs: Record<number, Rpc | undefined> = {};
      for (const c of [chains.base, chains.lasna]) if (c.rpc) rpcs[c.id] = rpcFor(c);
      const checks = await checkLegs(
        loops.flatMap((l) => l.legs),
        rpcs,
        (done, total) => setLoad({ status: "loading", done, total }),
      );
      setLoad({ status: "ok", checks });
    } catch (e) {
      setLoad({ status: "error", error: rpcError(e) });
    }
  }, [chains, loops]);
  useEffect(() => {
    void check();
  }, [check]);

  const lasna = data.mini.lasna;
  const tally = load.status === "ok" ? tallyChecks(load.checks) : null;
  return (
    <div className="panel" data-state="ran">
      <div className="panel-head">
        <LabelChip label="On-chain replay" />
        <span className="pill ok">ran on 2026-12-03; over</span>
        <span className="pill neutral">REPLAY, not live; no claims</span>
      </div>
      <Prose
        data={data}
        page="live"
        name="mini-ran-miss"
        base={base}
        className="notice"
        vars={{
          events: int(run.trace.events),
          hash: shortHex(run.trace.hash),
          foundryEvents: int(run.trace.foundryEvents),
          foundryHash: shortHex(run.trace.foundryHash),
        }}
      />
      <Prose
        data={data}
        page="live"
        name="mini-ran-what"
        base={base}
        vars={{
          opened: run.tape.opened.slice(11, 16),
          closed: run.tape.closed.slice(11, 16),
          ticks: int(run.tape.ticks),
          frames: int(run.tape.frames),
          hashMatches: run.tape.hashMatches && run.tape.scheduleMatches ? "both matched" : "did not both match",
        }}
      />
      {lasna ? (
        <p className="small muted">
          On Lasna: Foresight (FR-LAB) <AddressLink chain={chains.lasna} address={lasna.frLab} />
          {lasna.rrB ? (
            <>
              , the team's scheduler for vault B (RR-B) <AddressLink chain={chains.lasna} address={lasna.rrB} />
            </>
          ) : null}
          {lasna.rrA ? (
            <>
              , for vault A (RR-A) <AddressLink chain={chains.lasna} address={lasna.rrA} />
            </>
          ) : null}
          {lasna.registry ? (
            <>
              , the PreRegistry <AddressLink chain={chains.lasna} address={lasna.registry} />
            </>
          ) : null}
          ; locked in block {int(run.lock.block)}, <TxLink chain={chains.lasna} tx={run.lock.tx} />.
        </p>
      ) : null}

      <div className="panel-head">
        <h3>Three of its loops</h3>
        <button type="button" className="button" onClick={check} disabled={load.status === "loading"}>
          {load.status === "loading" ? "Checking…" : "Check again"}
        </button>
      </div>
      <Prose
        data={data}
        page="live"
        name="mini-ran-loops"
        base={base}
        vars={{
          file: run.file,
          publishVerified: run.summary.publishVerified,
          publishLoops: run.summary.publishLoops,
          rebalanceVerified: run.summary.rebalanceVerified,
          rebalanceLoops: run.summary.rebalanceLoops,
        }}
      />
      {load.status === "loading" ? (
        <p className="progress" role="status">
          Looking up each transaction{load.total > 1 ? ` (${load.done} of ${load.total})` : ""}…
        </p>
      ) : null}
      {load.status === "error" ? <Prose data={data} page="live" name="rpc-error" vars={{ error: load.error }} className="notice error" /> : null}
      {tally ? <Prose data={data} page="live" name="mini-ran-checked" vars={{ ok: tally.ok, total: tally.total }} /> : null}
      <ShowcaseTable loops={loops} chains={chains} checks={load.status === "ok" ? load.checks : null} />

      {run.gate ? (
        <Prose
          data={data}
          page="live"
          name="mini-ran-gate"
          base={base}
          vars={{ block: int(run.gate.block), utc: run.gate.utc.slice(11, 19), coverage: run.gate.coverage.toFixed(3) }}
        />
      ) : null}
      <Prose data={data} page="live" name="mini-ran-skips" base={base} vars={{ n: run.pokeSkips.length }} />
      <SkipsTable run={run} lasna={chains.lasna} />
      <Prose data={data} page="live" name="mini-ran-runs" base={base} vars={{ n: run.runsB.length }} />
      <RunsTable run={run} chains={chains} />
    </div>
  );
}

export function ShowcaseTable({
  loops,
  chains,
  checks,
}: {
  loops: MiniRunLoop[];
  chains: { base: ChainInfo; lasna: ChainInfo };
  checks: Map<string, LegCheck> | null;
}) {
  const chainOf = (id: number) => (id === chains.lasna.id ? chains.lasna : chains.base);
  return (
    <div className="table-scroll" tabIndex={0}>
      <table data-table="mini-loops">
        <caption className="small muted" style={{ captionSide: "bottom", textAlign: "left", padding: "0.5rem 0.75rem" }}>
          From reports/mini-onchain.json; each transaction links to its chain's explorer.
        </caption>
        <thead>
          <tr>
            <th>Loop</th>
            <th>Step</th>
            <th>Chain</th>
            <th>Transaction</th>
            <th>What it holds</th>
            <th className="num">Block</th>
            <th>Read now</th>
          </tr>
        </thead>
        <tbody>
          {loops.flatMap((l, i) =>
            l.legs.map((g, k) => {
              const chain = chainOf(g.chainId);
              const c = checks?.get(g.tx.toLowerCase());
              const [cls, text] = c ? STATE_TEXT[c.state] : ["neutral", "not read yet"];
              return (
                <tr key={`${i}-${k}`} data-loop={i}>
                  {k === 0 ? (
                    <th scope="rowgroup" rowSpan={l.legs.length}>
                      {i + 1}. {loopTitle(l)}
                    </th>
                  ) : null}
                  <td>{ROLE_NAMES[g.role] ?? g.role}</td>
                  <td>{chain.name}</td>
                  <td>
                    <TxLink chain={chain} tx={g.tx} />
                  </td>
                  <td className="small">{g.events.join("; ")}</td>
                  <td className="num">{int(g.block)}</td>
                  <td>
                    <span className={`pill ${cls}`}>{text}</span>
                  </td>
                </tr>
              );
            }),
          )}
        </tbody>
      </table>
    </div>
  );
}

export function SkipsTable({ run, lasna }: { run: MiniRun; lasna: ChainInfo }) {
  if (!run.pokeSkips.length) return null;
  return (
    <div className="table-scroll" tabIndex={0}>
      <table data-table="mini-skips">
        <thead>
          <tr>
            <th className="num">Publish</th>
            <th>Held back in (Lasna)</th>
            <th>Why</th>
            <th>The scheduler's last run</th>
            <th className="num">Blocks short of its gap</th>
          </tr>
        </thead>
        <tbody>
          {run.pokeSkips.map((k) => (
            <tr key={k.tx}>
              <td className="num">{k.epoch}</td>
              <td>
                <TxLink chain={lasna} tx={k.tx} /> <span className="small muted">block {int(k.block)}</span>
              </td>
              <td className="mono small">{k.reason}</td>
              <td className="small">
                request …{k.lastRunRequest.slice(-3)}, on {plainTrigger(k.lastRunTrigger)}, {k.lastRunStatus}
              </td>
              <td className="num">
                {int(k.blocksShort)} <span className="small muted">of {int(k.minGapBlocks)}</span>
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

export function RunsTable({ run, chains }: { run: MiniRun; chains: { base: ChainInfo; lasna: ChainInfo } }) {
  if (!run.runsB.length) return null;
  return (
    <div className="table-scroll" tabIndex={0}>
      <table data-table="mini-runs">
        <thead>
          <tr>
            <th>Request</th>
            <th>Started by</th>
            <th>Request (Lasna)</th>
            <th>The team allocator's answer (Base Sepolia)</th>
            <th className="num">Moved (tWETH)</th>
            <th>Foresight</th>
          </tr>
        </thead>
        <tbody>
          {run.runsB.map((r) => (
            <tr key={r.requestId}>
              <td className="mono small">…{r.requestId.slice(-3)}</td>
              <td className="small">{plainTrigger(r.trigger)}</td>
              <td>
                <TxLink chain={chains.lasna} tx={r.requestTx} />
              </td>
              <td>
                <TxLink chain={chains.base} tx={r.callbackTx} /> <span className="pill neutral">{r.status}</span>
              </td>
              <td className="num">{r.movedTokens === "0" ? "0" : Number(r.movedTokens).toFixed(3)}</td>
              <td className="small">{r.observed ? "observed it" : "—"}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
