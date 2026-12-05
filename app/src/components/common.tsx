// Shared pieces: the page frame, prose sections, labels, explorer links and copyable commands.

import { useEffect, useState, type ReactNode } from "react";

import { fill, section } from "../lib/content.ts";
import { addressUrl, shortHex, txUrl } from "../lib/format.ts";
import { irisSvg, TIER_OPENNESS } from "../lib/iris.ts";
import { startMotion } from "../lib/motion.ts";
import type { ChainInfo, SiteData } from "../lib/site-data.ts";

export type PageKey = "home" | "live" | "prereg";

/** Relative path from a page to the site root. */
export const BASE: Record<PageKey, string> = { home: "./", live: "../", prereg: "../" };

const NAV: { key: PageKey; href: string; text: string }[] = [
  { key: "home", href: "", text: "Overview" },
  { key: "live", href: "live/", text: "On chain" },
  { key: "prereg", href: "prereg/", text: "Pre-registration" },
];

/** The source, for judges and anyone checking the claims. */
export const REPO_URL = "https://github.com/OoJae/foresight";

/** The brand mark: the Gate at the calibrated tier, flattened (brand/BRAND.md). */
const MARK = irisSvg(TIER_OPENNESS.calibrated, { size: 64, title: "Foresight" });

/** The inner pages' watermark: the Gate as each page stands. On chain the Mini's gate opened (calibrated); the
 * pre-registration is sealed (closed). */
const WATERMARK: Record<"live" | "prereg", string> = {
  live: irisSvg(TIER_OPENNESS.calibrated, { size: 720 }),
  prereg: irisSvg(TIER_OPENNESS.closed, { size: 720 }),
};

export function Layout({ page, data, children }: { page: PageKey; data: SiteData; children: ReactNode }) {
  const base = BASE[page];
  useEffect(() => startMotion(), []);
  return (
    <>
      <a className="skip" href="#main">
        Skip to content
      </a>
      <header className="fs-header">
        <a className="fs-brand" href={base || "./"} aria-label="Foresight, home">
          <span aria-hidden="true" dangerouslySetInnerHTML={{ __html: MARK }} />
          Foresight
        </a>
        <nav className="fs-nav" aria-label="Pages">
          {NAV.map((n) => (
            <a key={n.key} href={`${base}${n.href}` || "./"} aria-current={n.key === page ? "page" : undefined}>
              {n.text}
            </a>
          ))}
          <a className="fs-nav-ext" href={REPO_URL} rel="noopener">
            GitHub
          </a>
        </nav>
      </header>
      <main id="main" className={page === "home" ? "fs-main" : "fs-main fs-page"}>
        {page === "home" ? null : (
          <div className="fs-watermark" aria-hidden="true" dangerouslySetInnerHTML={{ __html: WATERMARK[page] }} />
        )}
        {children}
      </main>
      <footer className="fs-footer">
        <span className="fs-sign">Foresight</span>
        <span>
          Source, tests and every record behind this site: <a href={REPO_URL}>github.com/OoJae/foresight</a>.
        </span>
        <span>
          Built {data.builtAt.slice(0, 16).replace("T", " ")} UTC from the repository's committed records. Live values are
          read in your browser from public RPC endpoints; nothing is signed or sent.
        </span>
        <span>
          Every result carries one of five labels: Live (mainnet shadow), On-chain replay, On-chain test, Foundry, Twin;
          the fixed-point row, a Python recomputation of the chain's arithmetic, carries its study label.
        </span>
      </footer>
    </>
  );
}

/** A prose section from src/content/<page>.md, placeholders filled. Renders nothing when the section is missing. */
export function Prose({
  data,
  page,
  name,
  vars,
  base = "./",
  wide = false,
  className = "",
}: {
  data: SiteData;
  page: string;
  name: string;
  vars?: Record<string, string | number>;
  base?: string;
  wide?: boolean;
  className?: string;
}) {
  const html = section(data, page, name);
  if (html === null) return null;
  return (
    <div
      className={`prose${wide ? " wide" : ""}${className ? ` ${className}` : ""}`}
      data-section={`${page}:${name}`}
      dangerouslySetInnerHTML={{ __html: fill(html, vars, base) }}
    />
  );
}

export type LabelName = "Live (mainnet shadow)" | "On-chain replay" | "On-chain test" | "Foundry" | "Twin";

const LABEL_KEY: Record<LabelName, string> = {
  "Live (mainnet shadow)": "live",
  "On-chain replay": "replay",
  "On-chain test": "test",
  Foundry: "foundry",
  Twin: "twin",
};

export function LabelChip({ label }: { label: LabelName }) {
  return (
    <span className="chip" data-label={LABEL_KEY[label]}>
      {label}
    </span>
  );
}

export function TxLink({ chain, tx }: { chain: ChainInfo; tx: string | undefined }) {
  if (!tx) return <span className="muted">—</span>;
  return (
    <a className="mono" href={txUrl(chain, tx)} title={`${tx} on ${chain.name}`} target="_blank" rel="noopener noreferrer">
      {shortHex(tx)}
    </a>
  );
}

export function AddressLink({ chain, address, full = false }: { chain: ChainInfo; address: string; full?: boolean }) {
  return (
    <a
      className="mono"
      href={addressUrl(chain, address)}
      title={`${address} on ${chain.name}`}
      target="_blank"
      rel="noopener noreferrer"
    >
      {full ? address : shortHex(address, 8, 6)}
    </a>
  );
}

/** A shell command with a copy button. Commands never carry `#` comments (the user's zsh breaks on them). */
export function Command({ cmd, caption }: { cmd: string; caption?: string }) {
  const [copied, setCopied] = useState(false);
  const copy = async () => {
    try {
      await navigator.clipboard.writeText(cmd);
      setCopied(true);
      setTimeout(() => setCopied(false), 1500);
    } catch {
      setCopied(false);
    }
  };
  return (
    <div className="cmd">
      {caption ? <span className="cap">{caption}</span> : null}
      <pre tabIndex={0}>
        <code>{cmd}</code>
      </pre>
      <button type="button" className="button" onClick={copy} aria-label={`Copy: ${caption ?? "command"}`}>
        {copied ? "Copied" : "Copy"}
      </button>
    </div>
  );
}

export function Section({ id, title, children }: { id?: string; title?: ReactNode; children: ReactNode }) {
  return (
    <section className="section" id={id} aria-labelledby={id && title ? `${id}-title` : undefined}>
      {title ? <h2 id={id ? `${id}-title` : undefined}>{title}</h2> : null}
      {children}
    </section>
  );
}
