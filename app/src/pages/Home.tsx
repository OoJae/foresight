// The home page: what Foresight is, the pre-registered verdict of the Foundry replay, the hero chart slot (or its
// pending panel), where each result comes from, and the README's result table.

import { BASE, LabelChip, Layout, Prose, Section, type LabelName } from "../components/common.tsx";
import { HeroChart } from "../components/HeroChart.tsx";
import { fill, section } from "../lib/content.ts";
import { statusRows } from "../lib/panels.ts";
import type { SiteData } from "../lib/site-data.ts";
import { s02TallyText, s02VerdictText } from "../lib/tally.ts";

/** The separator of ReadmeResults.rows (scripts/build-data.ts CELL_SEP). */
export const CELL_SEP = " | ";

const LABELS: readonly string[] = ["Live (mainnet shadow)", "On-chain replay", "On-chain test", "Foundry", "Twin"];

/**
 * A result row's label: one of the five as a LabelChip; anything else is a study label (the fixed-point row, a Python
 * recomputation of the chain's arithmetic, not float twin), shown as its own chip.
 */
export function RowLabel({ label }: { label: string }) {
  if (LABELS.includes(label)) return <LabelChip label={label as LabelName} />;
  return (
    <span className="chip" data-label="study" title="Not float twin: a Python recomputation of the chain's arithmetic; its labels are in the Study column">
      {label}
    </span>
  );
}

const STATE_PILL: Record<string, [string, string]> = {
  live: ["ok", "on chain"],
  ran: ["ok", "ran on chain; over"],
  partial: ["pending", "partly deployed"],
  pending: ["pending", "pending"],
  done: ["neutral", "done"],
};

export function HeroSlot({ data, base }: { data: SiteData; base: string }) {
  const demo = data.demo;
  if (demo.hero) {
    return (
      <div className="panel" data-hero="chart">
        <div className="panel-head">
          <LabelChip label={demo.hero.venue === "On-chain replay" ? "On-chain replay" : "Foundry"} />
          <span className="small muted">{demo.hero.label}</span>
        </div>
        <HeroChart hero={demo.hero} explorer={demo.hero.venue === "On-chain replay" ? data.chains.baseSepolia : null} />
        <Prose
          data={data}
          page="home"
          name="hero-caption"
          base={base}
          vars={{ venue: demo.hero.venue === "Foundry" ? "in Foundry (make demo)" : "executed on Lasna and Base Sepolia", market: demo.hero.market }}
          className="small muted"
        />
        <Prose data={data} page="home" name="hero-strips" base={base} className="small muted" />
      </div>
    );
  }
  if (demo.present) {
    return (
      <div className="panel pending" data-hero="invalid">
        <span className="pill pending">Not drawn</span>
        <Prose data={data} page="home" name="hero-invalid" base={base} />
        <ul className="small">
          {demo.problems.map((p) => (
            <li key={p}>{p}</li>
          ))}
        </ul>
      </div>
    );
  }
  return (
    <div className="panel pending" data-hero="pending">
      <span className="pill pending">Pending</span>
      <Prose data={data} page="home" name="hero-pending" base={base} />
    </div>
  );
}

/** The pre-registered verdict of the KelpDAO day replayed in Foundry, first, with its label (README "Pre-registered results"). */
export function ReplayVerdict({ data, base }: { data: SiteData; base: string }) {
  if (section(data, "home", "replay") === null) return null;
  return (
    <div className="panel" data-verdict="replay">
      <div className="panel-head">
        <LabelChip label="Foundry" />
        <span className="small muted">The pre-registered verdict, as it came out: a replay of a seen day, no claims</span>
      </div>
      <Prose data={data} page="home" name="replay" base={base} />
    </div>
  );
}

export function StatusTable({ data, base }: { data: SiteData; base: string }) {
  const s02 = s02TallyText(data);
  const s02Verdict = s02VerdictText(data);
  return (
    <div className="table-scroll" tabIndex={0}>
      <table>
        <thead>
          <tr>
            <th>Label</th>
            <th>Status</th>
            <th>What it is, and where it stands</th>
          </tr>
        </thead>
        <tbody>
          {statusRows(data).map((r) => {
            const [cls, text] = STATE_PILL[r.state];
            const html = section(data, "home", r.key);
            return (
              <tr key={r.label} data-status={r.key}>
                <td>
                  <LabelChip label={r.label as LabelName} />
                </td>
                <td>
                  <span className={`pill ${cls}`}>{text}</span>
                </td>
                <td>
                  {html ? (
                    <div className="prose wide" dangerouslySetInnerHTML={{ __html: fill(html, { s02Tally: s02, s02Verdict }, base) }} />
                  ) : null}
                </td>
              </tr>
            );
          })}
        </tbody>
      </table>
    </div>
  );
}

/** The README's result table, rows as the README writes them (cells joined by " | "), with its text around it. */
export function ResultsTable({ results, base }: { results: NonNullable<SiteData["readmeResults"]>; base: string }) {
  const html = (h: string) => ({ __html: fill(h, {}, base) });
  return (
    <div className="section">
      {results.before ? <div className="prose" dangerouslySetInnerHTML={html(results.before)} /> : null}
      <div className="table-scroll results" tabIndex={0}>
        <table>
          <thead>
            <tr>
              {results.header.map((h, i) => (
                <th key={i} dangerouslySetInnerHTML={html(h)} />
              ))}
            </tr>
          </thead>
          <tbody>
            {results.rows.map((row, r) => (
              <tr key={r}>
                {row.split(CELL_SEP).map((c, i) =>
                  i === 0 ? (
                    <td key={i}>
                      <RowLabel label={c} />
                    </td>
                  ) : (
                    <td key={i} dangerouslySetInnerHTML={html(c)} />
                  ),
                )}
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      {results.after ? <div className="prose small muted" dangerouslySetInnerHTML={html(results.after)} /> : null}
    </div>
  );
}

export function HomePage({ data }: { data: SiteData }) {
  const base = BASE.home;
  return (
    <Layout page="home" data={data}>
      <Section id="top">
        <header>
          <h1>Foresight</h1>
        </header>
        <Prose data={data} page="home" name="intro" base={base} className="lede" />
        <ReplayVerdict data={data} base={base} />
        <Prose data={data} page="home" name="found" base={base} />
        <Prose data={data} page="home" name="gap" base={base} className="muted" />
      </Section>

      <Section id="hero">
        <Prose data={data} page="home" name="hero-title" base={base} />
        <HeroSlot data={data} base={base} />
      </Section>

      <Section id="status" title="Where each result comes from">
        <Prose data={data} page="home" name="labels" base={base} />
        <StatusTable data={data} base={base} />
        <Prose data={data} page="home" name="prereg-link" base={base} />
      </Section>

      <Section id="results" title={data.readmeResults?.heading ?? "What we found"}>
        {data.readmeResults ? (
          <>
            <Prose data={data} page="home" name="results-intro" base={base} />
            <ResultsTable results={data.readmeResults} base={base} />
          </>
        ) : (
          <Prose data={data} page="home" name="results-missing" base={base} className="notice" />
        )}
      </Section>
    </Layout>
  );
}
