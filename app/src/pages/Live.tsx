// The live page (spec D36): FR-MAIN (Live, mainnet shadow), the Mini (On-chain replay) and S0.2 (On-chain test), each
// read in the browser; a contract that is not deployed says so and lists what will appear.

import { AddressLink, BASE, LabelChip, Layout, Prose, Section } from "../components/common.tsx";
import { FrPanel } from "../components/FrPanel.tsx";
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

export function LivePage({ data }: { data: SiteData }) {
  const base = BASE.live;
  return (
    <Layout page="live" data={data}>
      <Section id="top">
        <header>
          <h1>Live</h1>
        </header>
        <Prose data={data} page="live" name="intro" base={base} vars={{ builtAt: `${data.builtAt.slice(0, 16).replace("T", " ")} UTC` }} />
      </Section>

      <Section id="fr-main">
        <Prose data={data} page="live" name="frmain-title" base={base} />
        <FrPanel data={data} panel={frMainPanel(data)} pendingSection="frmain-pending" introSection="frmain-intro" base={base} />
      </Section>

      <Section id="mini">
        <Prose data={data} page="live" name="mini-title" base={base} />
        <FrPanel data={data} panel={miniFrPanel(data)} pendingSection="mini-pending" introSection="mini-intro" base={base} />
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
    </Layout>
  );
}
