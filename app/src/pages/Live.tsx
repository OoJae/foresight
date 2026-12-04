// The live page (spec D36): the Mini (On-chain replay), S0.2 and O2 (On-chain test), then FR-MAIN (Live, mainnet shadow,
// not deployed), each read in the browser; a contract that is not deployed says so and lists what will appear. The Mini's run is over:
// its recorded result comes first (misses first), with its loops looked up on chain, then FR-LAB's state as it was
// left. O2 (On-chain test), run and stopped, is a static record: its probe's address and its two transactions, no read.

import { AddressLink, BASE, LabelChip, Layout, Prose, Section } from "../components/common.tsx";
import { FrPanel } from "../components/FrPanel.tsx";
import { MiniRunSection } from "../components/MiniRun.tsx";
import { S02Section } from "../components/S02.tsx";
import { frMainPanel, miniFrPanel } from "../lib/panels.ts";
import type { SiteData } from "../lib/site-data.ts";

export function MiniBaseTable({ data }: { data: SiteData }) {
  const b = data.mini.base;
  if (!b) return null;
  const chain = data.chains.baseSepolia;
  const rows: [string, string][] = [
    ["Vault A (the team's bot)", b.vaultA],
    ["Vault B (Foresight)", b.vaultB],
    ["The team's allocator, vault A", b.allocA],
    ["The team's allocator, vault B", b.allocB],
    ["ForecastStore", b.store],
    ["ForesightStrategy", b.strategy],
    ["The team's Equalize strategy", b.equalize],
    ["TapeDriver", b.driver],
  ];
  return (
    <div className="table-scroll" tabIndex={0}>
      <table>
        <thead>
          <tr>
            <th>Contract (Base Sepolia)</th>
            <th>Address</th>
          </tr>
        </thead>
        <tbody>
          {rows.map(([k, v]) => (
            <tr key={k}>
              <th scope="row">{k}</th>
              <td>
                <AddressLink chain={chain} address={v} full />
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

/** O2's static record: run on Lasna on 2026-12-03 and stopped, so nothing is read live. */
export function O2Panel({ data, base }: { data: SiteData; base: string }) {
  const o2 = data.o2;
  if (!o2) return <Prose data={data} page="live" name="o2-none" base={base} />;
  const lasna = data.chains.lasna;
  return (
    <div className="panel" data-o2="stopped">
      <div className="panel-head">
        <LabelChip label="On-chain test" />
        <span className="pill ok">passed</span>
        <span className="pill neutral">stopped</span>
        <span className="small muted">
          The probe <AddressLink chain={lasna} address={o2.probe} />
        </span>
      </div>
      <Prose data={data} page="live" name="o2-body" base={base} />
      <Prose data={data} page="live" name="o2-record" base={base} vars={{ file: o2.file }} />
    </div>
  );
}

export function LivePage({ data }: { data: SiteData }) {
  const base = BASE.live;
  return (
    <Layout page="live" data={data}>
      <Section id="top">
        <header>
          <p className="eyebrow">Read in your browser · nothing signed</p>
          <h1 className="fs-page-title">
            The loop, <em>on chain.</em>
          </h1>
        </header>
        <Prose data={data} page="live" name="intro" base={base} vars={{ builtAt: `${data.builtAt.slice(0, 16).replace("T", " ")} UTC` }} />
      </Section>

      <Section id="mini">
        <Prose data={data} page="live" name="mini-title" base={base} />
        {data.mini.run ? <MiniRunSection data={data} run={data.mini.run} base={base} /> : null}
        <FrPanel
          data={data}
          panel={miniFrPanel(data)}
          pendingSection="mini-pending"
          introSection={data.mini.run ? "mini-ran-intro" : "mini-intro"}
          base={base}
        />
        {data.mini.base ? (
          <div className="panel">
            <div className="panel-head">
              <LabelChip label="On-chain replay" />
              <span className="pill ok">deployed</span>
            </div>
            <Prose data={data} page="live" name="mini-base" base={base} vars={{ file: data.mini.base.file }} />
            <MiniBaseTable data={data} />
          </div>
        ) : null}
      </Section>

      <Section id="s02">
        <Prose data={data} page="live" name="s02-title" base={base} />
        <S02Section data={data} base={base} />
      </Section>

      <Section id="o2">
        <Prose data={data} page="live" name="o2-title" base={base} />
        <O2Panel data={data} base={base} />
      </Section>

      <Section id="fr-main">
        <Prose data={data} page="live" name="frmain-title" base={base} />
        <FrPanel data={data} panel={frMainPanel(data)} pendingSection="frmain-pending" introSection="frmain-intro" base={base} />
      </Section>
    </Layout>
  );
}
