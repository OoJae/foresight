// S0.2 on the live page: the loop table read live from Lasna and Base Sepolia (as ops/loops.ts reads it), and the
// committed snapshot reports/s02-loops.json beside it.

import { useCallback, useEffect, useMemo, useState } from "react";

import type { Loop } from "../lib/decode.ts";
import { int } from "../lib/format.ts";
import { rpcError } from "../lib/rpc.ts";
import { readS02, type S02Read } from "../lib/s02.ts";
import { PASS_MARK, s02Verdict, tallyVars, type S02Verdict, type TallyInput } from "../lib/tally.ts";
import type { ChainInfo, S02Snapshot, SiteData, SnapLoop, SpikeS02 } from "../lib/site-data.ts";
import { AddressLink, LabelChip, Prose, TxLink } from "./common.tsx";

/** One row of the loop table, from a live loop or a snapshot loop. */
export interface LoopRow {
  n: string;
  ping?: string;
  pokeOrSkip?: string;
  requestId?: string;
  processed?: string;
  status: string;
  pass: boolean;
  ack?: string;
  timing?: string;
}

function timing(blocks?: bigint | string, seconds?: number): string | undefined {
  if (blocks === undefined) return undefined;
  return `${blocks} blocks${seconds !== undefined ? `, ${seconds} s` : ""}`;
}

export function rowFromLoop(l: Loop): LoopRow {
  return {
    n: l.n.toString(),
    ping: l.ping?.tx,
    pokeOrSkip: l.poke?.tx ?? l.skip?.tx,
    requestId: l.requestId !== undefined ? `0x${l.requestId.toString(16)}` : undefined,
    processed: l.processed?.tx,
    status: l.outcome,
    pass: l.pass,
    ack: l.ack?.tx,
    timing: timing(l.baseBlocks, l.baseSeconds),
  };
}

export function rowFromSnap(l: SnapLoop): LoopRow {
  return {
    n: l.n,
    ping: l.ping?.tx,
    pokeOrSkip: l.poke?.tx ?? l.skip?.tx,
    requestId: l.requestId !== undefined && /^\d+$/.test(l.requestId) ? `0x${BigInt(l.requestId).toString(16)}` : l.requestId,
    processed: l.processed?.tx,
    status: l.outcome,
    pass: l.pass,
    ack: l.ack?.tx,
    timing: timing(l.baseBlocks, l.baseSeconds),
  };
}

export function LoopTable({ rows, base, lasna, caption }: { rows: LoopRow[]; base: ChainInfo; lasna: ChainInfo; caption: string }) {
  return (
    <div className="table-scroll" tabIndex={0}>
      <table>
        <caption className="small muted" style={{ captionSide: "bottom", textAlign: "left", padding: "0.5rem 0.75rem" }}>
          {caption}
        </caption>
        <thead>
          <tr>
            <th className="num">n</th>
            <th>Ping (Base Sepolia)</th>
            <th>Poke and request (Lasna)</th>
            <th>Request id</th>
            <th>Allocator (Base Sepolia)</th>
            <th>Outcome</th>
            <th>Ack (Lasna)</th>
            <th className="num">Ping to callback</th>
          </tr>
        </thead>
        <tbody>
          {rows.map((r) => (
            <tr key={r.n}>
              <td className="num">{r.n}</td>
              <td>
                <TxLink chain={base} tx={r.ping} />
              </td>
              <td>
                <TxLink chain={lasna} tx={r.pokeOrSkip} />
              </td>
              <td className="mono small">{r.requestId ?? "—"}</td>
              <td>
                <TxLink chain={base} tx={r.processed} />
              </td>
              <td>
                <span className={`pill ${r.pass ? "ok" : r.status.startsWith("skipped") ? "neutral" : "pending"}`}>{r.status}</span>
              </td>
              <td>
                <TxLink chain={lasna} tx={r.ack} />
              </td>
              <td className="num">{r.timing ?? "—"}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

type Load = { status: "loading"; stage: string; done: number; total: number } | { status: "error"; error: string } | { status: "ok"; read: S02Read };

export function S02Section({ data, base }: { data: SiteData; base: string }) {
  const spike = data.spike;
  if (!spike) return <Prose data={data} page="live" name="s02-none" />;
  return <S02Live data={data} spike={spike} base={base} />;
}

function S02Live({ data, spike, base }: { data: SiteData; spike: SpikeS02; base: string }) {
  const chains = useMemo(() => ({ base: data.chains.baseSepolia, lasna: data.chains.lasna }), [data.chains]);
  const [load, setLoad] = useState<Load>({ status: "loading", stage: "starting", done: 0, total: 1 });
  const run = useCallback(async () => {
    setLoad({ status: "loading", stage: "starting", done: 0, total: 1 });
    try {
      const read = await readS02(spike, data.s02Snapshot, chains, (stage, done, total) =>
        setLoad({ status: "loading", stage, done, total }),
      );
      setLoad({ status: "ok", read });
    } catch (e) {
      setLoad({ status: "error", error: rpcError(e) });
    }
  }, [spike, data.s02Snapshot, chains]);
  useEffect(() => {
    void run();
  }, [run]);

  return (
    <div className="section">
      <div className="panel">
        <div className="panel-head">
          <LabelChip label="On-chain test" />
          <span className="small muted">
            SpikePing <AddressLink chain={chains.base} address={spike.ping} />, SpikePoker{" "}
            <AddressLink chain={chains.lasna} address={spike.poker} />, the team's ReallocationReactive{" "}
            <AddressLink chain={chains.lasna} address={spike.rr} />, the team's allocator{" "}
            <AddressLink chain={chains.base} address={spike.allocator} />
          </span>
        </div>
        <Prose data={data} page="live" name="s02-intro" base={base} />
        <div className="panel-head">
          <h3>Read now</h3>
          <button type="button" className="button" onClick={run} disabled={load.status === "loading"}>
            {load.status === "loading" ? "Reading…" : "Read again"}
          </button>
        </div>
        <Prose data={data} page="live" name="s02-live" />
        {load.status === "loading" ? (
          <p className="progress" role="status">
            {load.stage}
            {load.total > 1 ? ` (${load.done} of ${load.total} block ranges)` : ""}…
          </p>
        ) : null}
        {load.status === "error" ? <Prose data={data} page="live" name="rpc-error" vars={{ error: load.error }} className="notice error" /> : null}
        {load.status === "ok" ? (
          <>
            <Tally data={data} loops={load.read.loops} mark={data.s02Snapshot?.passMark ?? PASS_MARK} />
            <LoopTable
              rows={load.read.loops.map(rowFromLoop)}
              base={chains.base}
              lasna={chains.lasna}
              caption={`Read at Base Sepolia block ${int(load.read.baseHead)} and Lasna block ${int(load.read.lasnaHead)}; the spike scheduler was deployed in Lasna block ${int(load.read.rrDeployBlock)}.`}
            />
          </>
        ) : null}
      </div>
      <Snapshot data={data} snapshot={data.s02Snapshot} />
    </div>
  );
}

const VERDICT_PILL: Record<S02Verdict, [string, string]> = {
  pass: ["ok", "pass"],
  "not-yet": ["pending", "not yet"],
  failed: ["bad", "failed"],
};

/** The tally sentence and S0.2's verdict (ops/loops.ts `s02Verdict`) for a set of loops. */
export function Tally({ data, loops, mark }: { data: SiteData; loops: TallyInput[]; mark: number }) {
  const verdict = s02Verdict(loops, mark);
  const vars = tallyVars(loops, mark);
  const [cls, text] = VERDICT_PILL[verdict];
  return (
    <div className="s02-tally" data-verdict={verdict}>
      <Prose data={data} page="live" name="s02-tally" vars={vars} />
      <p>
        <span className={`pill ${cls}`}>S0.2 verdict: {text}</span>
      </p>
      <Prose data={data} page="live" name={`s02-verdict-${verdict}`} vars={vars} />
    </div>
  );
}

export function Snapshot({ data, snapshot }: { data: SiteData; snapshot: S02Snapshot | null }) {
  const chains = { base: data.chains.baseSepolia, lasna: data.chains.lasna };
  if (!snapshot) return <Prose data={data} page="live" name="s02-snapshot-missing" className="panel pending" />;
  return (
    <div className="panel">
      <div className="panel-head">
        <LabelChip label="On-chain test" />
        <h3>Committed snapshot</h3>
      </div>
      <Prose
        data={data}
        page="live"
        name="s02-snapshot"
        vars={{
          file: snapshot.file,
          baseHead: int(snapshot.baseHead),
          lasnaHead: int(snapshot.lasnaHead),
          verdictLine: snapshot.verdict ?? "none written",
        }}
      />
      <Tally data={data} loops={snapshot.loops} mark={snapshot.passMark ?? PASS_MARK} />
      <LoopTable rows={snapshot.loops.map(rowFromSnap)} base={chains.base} lasna={chains.lasna} caption={`From ${snapshot.file}.`} />
    </div>
  );
}
