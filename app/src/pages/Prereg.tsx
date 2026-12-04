// The pre-registration page: the PREREG status (draft until F1), the DECLARE hashes and the warm-start hashes.

import { BASE, LabelChip, Layout, Prose, Section } from "../components/common.tsx";
import type { SiteData } from "../lib/site-data.ts";

export function PreregStatusPanel({ data }: { data: SiteData }) {
  const p = data.prereg;
  const frozen = p.frozenSha256 !== null;
  return (
    <div className={`panel${frozen ? "" : " pending"}`} data-prereg={frozen ? "frozen" : "draft"}>
      <div className="panel-head">
        <span className={`pill ${frozen ? "ok" : "pending"}`}>{frozen ? "Frozen (F1)" : "Draft"}</span>
      </div>
      <Prose data={data} page="prereg" name={frozen ? "prereg-frozen" : "prereg-draft"} />
      <dl className="kv">
        <dt>Frozen hash (sha256)</dt>
        <dd className="mono">{frozen ? p.frozenSha256 : "pending F1"}</dd>
        {frozen ? (
          <>
            <dt>Recorded in</dt>
            <dd className="mono">{p.frozenFile}</dd>
          </>
        ) : null}
        {!frozen && p.draftSha256 ? (
          <>
            <dt>Draft text at build time</dt>
            <dd>
              <span className="mono">{p.draftSha256}</span>{" "}
              <span className="small muted">({p.draftFile}; not a commitment)</span>
            </dd>
          </>
        ) : null}
      </dl>
      <Prose data={data} page="prereg" name="f2" />
    </div>
  );
}

export function DeclareTable({ data }: { data: SiteData }) {
  return (
    <div className="table-scroll" tabIndex={0}>
      <table>
        <thead>
          <tr>
            <th>File</th>
            <th>sha256</th>
            <th>Hashed (UTC)</th>
            <th>When it was written</th>
          </tr>
        </thead>
        <tbody>
          {data.declare.map((d) => (
            <tr key={d.file}>
              <th scope="row" className="mono small">
                {d.file}
              </th>
              <td className="mono small" style={{ overflowWrap: "anywhere", minWidth: "12rem" }}>
                {d.sha256}
              </td>
              <td className="small" style={{ whiteSpace: "nowrap" }}>
                {d.createdUtc.slice(0, 16).replace("T", " ")}
              </td>
              <td className="small">
                {d.postHoc ? <span className="pill pending">post hoc</span> : <span className="pill neutral">declared first</span>}{" "}
                {d.note}
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

export function WarmstartTable({ data }: { data: SiteData }) {
  const w = data.warmstart;
  if (!w) return <p className="muted">No warm-start record found (reports/warmstart/hashes.json).</p>;
  return (
    <div className="section">
      <div className="table-scroll" tabIndex={0}>
        <table>
          <thead>
            <tr>
              <th>Instance</th>
              <th>stateHash</th>
              <th>modelHash</th>
              <th>weightsHash</th>
            </tr>
          </thead>
          <tbody>
            {w.instances.map((i) => (
              <tr key={i.name}>
                <th scope="row">
                  {i.name}
                  <div className="small muted">
                    {i.hasBoard ? "coverage board carried" : "no board"}
                    {i.freezeBias ? ", frozen copy fixed" : ""}
                  </div>
                </th>
                <td className="mono small" style={{ overflowWrap: "anywhere" }}>
                  {i.stateHash}
                </td>
                <td className="mono small" style={{ overflowWrap: "anywhere" }}>
                  {i.modelHash}
                </td>
                <td className="mono small" style={{ overflowWrap: "anywhere" }}>
                  {i.weightsHash}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <dl className="kv">
        <dt>Tier parameters hash</dt>
        <dd className="mono small">{w.tierParamsHash}</dd>
        <dt>Model parameters hash</dt>
        <dd className="mono small">{w.modelParamsHash}</dd>
        <dt>Reservoir seed</dt>
        <dd className="mono small">{w.seed}</dd>
        <dt>Tape</dt>
        <dd className="small">{w.tape}</dd>
        <dt>Tape hash</dt>
        <dd className="mono small">{w.tapeHash}</dd>
        <dt>Tape id</dt>
        <dd className="mono small">{w.tapeId}</dd>
        <dt>Source</dt>
        <dd className="mono small">{w.file}</dd>
      </dl>
    </div>
  );
}

export function PreregPage({ data }: { data: SiteData }) {
  const base = BASE.prereg;
  return (
    <Layout page="prereg" data={data}>
      <Section id="top">
        <header>
          <p className="eyebrow">Declared before the run · hashed · sealed</p>
          <h1 className="fs-page-title">
            Declared <em>first.</em>
          </h1>
        </header>
        <Prose data={data} page="prereg" name="intro" base={base} className="lede" />
      </Section>
      <Section id="prereg">
        <Prose data={data} page="prereg" name="prereg-title" base={base} />
        <PreregStatusPanel data={data} />
        <Prose data={data} page="prereg" name="posthoc" base={base} />
      </Section>
      <Section id="declare">
        <Prose data={data} page="prereg" name="declare-title" base={base} />
        <Prose data={data} page="prereg" name="declare" base={base} />
        <DeclareTable data={data} />
      </Section>
      <Section id="warmstart">
        <Prose data={data} page="prereg" name="warmstart-title" base={base} />
        <div className="panel-head">
          <LabelChip label="Foundry" />
        </div>
        <Prose data={data} page="prereg" name="warmstart" base={base} />
        <WarmstartTable data={data} />
      </Section>
    </Layout>
  );
}
