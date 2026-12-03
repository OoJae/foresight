// Shared pieces: the page frame, prose sections, labels, explorer links and copyable commands.

import { useEffect, useState, type ReactNode } from "react";

import { fill, section } from "../lib/content.ts";
import { addressUrl, shortHex, txUrl } from "../lib/format.ts";
import type { ChainInfo, SiteData } from "../lib/site-data.ts";

export type PageKey = "home" | "live" | "prereg";

/** Relative path from a page to the site root. */
export const BASE: Record<PageKey, string> = { home: "./", live: "../", prereg: "../" };

const NAV: { key: PageKey; href: string; text: string }[] = [
  { key: "home", href: "", text: "Overview" },
  { key: "live", href: "live/", text: "Live" },
  { key: "prereg", href: "prereg/", text: "Pre-registration" },
];

export function Layout({ page, data, children }: { page: PageKey; data: SiteData; children: ReactNode }) {
  const base = BASE[page];
  return (
    <>
      <a className="skip" href="#main">
        Skip to content
      </a>
      <header className="site-header">
        <div className="inner">
          <a className="brand" href={base || "./"}>
            Foresight<span>a forecaster on Reactive, scored in public</span>
          </a>
          <nav className="site-nav" aria-label="Pages">
            {NAV.map((n) => (
              <a key={n.key} href={`${base}${n.href}` || "./"} aria-current={n.key === page ? "page" : undefined}>
                {n.text}
              </a>
            ))}
          </nav>
          <ThemeToggle />
        </div>
      </header>
      <main id="main" className="site-main">
        {children}
      </main>
      <footer className="site-footer">
        <div className="inner">
          <span>
            Built {data.builtAt.slice(0, 16).replace("T", " ")} UTC from the repository's committed records. Live values
            are read in your browser from public RPC endpoints; nothing is signed or sent.
          </span>
          <span>
            Every result carries one of five labels: Live (mainnet shadow), On-chain replay, On-chain test, Foundry,
            Twin; the fixed-point row, a Python recomputation of the chain's arithmetic, carries its study label.
          </span>
        </div>
      </footer>
    </>
  );
}

type Theme = "system" | "light" | "dark";

function readTheme(): Theme {
  try {
    const t = typeof window === "undefined" ? null : window.localStorage.getItem("foresight:theme");
    return t === "light" || t === "dark" ? t : "system";
  } catch {
    return "system";
  }
}

/** Light, dark or the system's choice; remembered in this browser only. */
export function ThemeToggle() {
  const [theme, setTheme] = useState<Theme>("system");
  useEffect(() => setTheme(readTheme()), []);
  useEffect(() => {
    const root = document.documentElement;
    if (theme === "system") root.removeAttribute("data-theme");
    else root.setAttribute("data-theme", theme);
    try {
      if (theme === "system") localStorage.removeItem("foresight:theme");
      else localStorage.setItem("foresight:theme", theme);
    } catch {
      /* storage unavailable: the choice lasts for this page view */
    }
  }, [theme]);
  const next: Record<Theme, Theme> = { system: "light", light: "dark", dark: "system" };
  return (
    <button type="button" className="theme-toggle" onClick={() => setTheme(next[theme])} aria-label={`Theme: ${theme}. Change theme`}>
      Theme: {theme}
    </button>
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
