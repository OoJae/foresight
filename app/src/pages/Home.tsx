// The home page: what Foresight is, the pre-registered verdict of the Foundry replay, the hero chart slot (or its
// pending panel), where each result comes from, and the README's result table.

import { BASE, LabelChip, Layout, Prose, type LabelName } from "../components/common.tsx";
import { IrisStage } from "../components/IrisStage.tsx";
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

/** An act's heading: its number in the page's true order and its title. */
function ActHead({ n, id, children }: { n: string; id: string; children: React.ReactNode }) {
  return (
    <div className="act-head" data-reveal>
      <span className="act-no">{n}</span>
      <h2 className="act-title" id={id}>
        {children}
      </h2>
    </div>
  );
}

/**
 * The landing page: the hero (the thesis, over the Gate), then four acts in their true order, misses first: the
 * verdict, the crunch, where each result comes from, and the record. Each act sets how far the Gate opens.
 */
export function HomePage({ data }: { data: SiteData }) {
  const base = BASE.home;
  return (
    <Layout page="home" data={data}>
      <IrisStage hero={data.demo.hero ?? null} />

      <section className="hero" id="top" data-iris="calibrated" aria-labelledby="hero-title">
        <p className="eyebrow">An on-chain learner on Reactive Network</p>
        <h1 className="display" id="hero-title">
          <span className="line">
            <span style={{ "--i": 0 } as React.CSSProperties}>Watches the run</span>
          </span>
          <span className="line">
            <span style={{ "--i": 1 } as React.CSSProperties}>the allocator</span>
          </span>
          <span className="line">
            <span style={{ "--i": 2 } as React.CSSProperties}>
              <em>never reacts to.</em>
            </span>
          </span>
        </h1>
        <Prose data={data} page="home" name="intro" base={base} className="lede" />
        <div className="cta-row">
          <a className="fs-button primary" href={`${base}live/`}>
            See the loop on chain
          </a>
          <a className="fs-button" href="#verdict">
            Read the verdict first
          </a>
        </div>
        <ol className="acts-index" aria-label="On this page">
          <li>
            <a href="#verdict">
              <span>01</span>The verdict
            </a>
          </li>
          <li>
            <a href="#crunch">
              <span>02</span>The crunch
            </a>
          </li>
          <li>
            <a href="#status">
              <span>03</span>Where it comes from
            </a>
          </li>
          <li>
            <a href="#results">
              <span>04</span>The record
            </a>
          </li>
        </ol>
      </section>

      <section className="act" id="verdict" data-iris="0.3" aria-labelledby="verdict-title">
        <ActHead n="01" id="verdict-title">
          The verdict, <em>first</em>
        </ActHead>
        <div className="act-body" data-reveal>
          <ReplayVerdict data={data} base={base} />
          <Prose data={data} page="home" name="intro-more" base={base} />
          <Prose data={data} page="home" name="found" base={base} />
          <Prose data={data} page="home" name="gap" base={base} className="muted" />
        </div>
      </section>

      <section className="act" id="crunch" data-iris="0.62" aria-labelledby="crunch-title">
        <ActHead n="02" id="crunch-title">
          What it <em>saw</em>
        </ActHead>
        <div className="act-body" data-reveal>
          <Prose data={data} page="home" name="hero-title" base={base} />
          <HeroSlot data={data} base={base} />
        </div>
      </section>

      <section className="act" id="status" data-iris="calibrated" aria-labelledby="status-title">
        <ActHead n="03" id="status-title">
          Where each result <em>comes from</em>
        </ActHead>
        <div className="act-body" data-reveal>
          <Prose data={data} page="home" name="labels" base={base} />
          <StatusTable data={data} base={base} />
          <Prose data={data} page="home" name="prereg-link" base={base} />
        </div>
      </section>

      <section className="act" id="results" data-iris="0.4" aria-labelledby="results-title">
        <ActHead n="04" id="results-title">
          {data.readmeResults?.heading ?? "What we found"}
        </ActHead>
        <div className="act-body" data-reveal>
          {data.readmeResults ? (
            <>
              <Prose data={data} page="home" name="results-intro" base={base} />
              <ResultsTable results={data.readmeResults} base={base} />
            </>
          ) : (
            <Prose data={data} page="home" name="results-missing" base={base} className="notice" />
          )}
        </div>
      </section>
    </Layout>
  );
}
