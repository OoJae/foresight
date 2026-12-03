// The site's prose comes from src/content/*.md (rendered at build time into site-data.json), so the claims lint
// (ops/claims_lint.ts) reads every sentence a visitor reads. Pages pick sections by name and fill `{{name}}`
// placeholders with escaped values.

import type { SiteData } from "./site-data.ts";

export const BASE_TOKEN = "@@BASE@@";

export function escapeHtml(s: string): string {
  return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
}

/** A section's HTML, or null when the content file has no such section. */
export function section(data: Pick<SiteData, "content">, page: string, key: string): string | null {
  return data.content[page]?.[key] ?? null;
}

/** The first section that exists among `keys`. */
export function firstSection(data: Pick<SiteData, "content">, page: string, keys: string[]): string | null {
  for (const k of keys) {
    const s = section(data, page, k);
    if (s !== null) return s;
  }
  return null;
}

/**
 * Fills `{{name}}` placeholders (values are text, escaped here) and the site-root token. An unknown placeholder is
 * left visible, so a missing value shows up in review instead of disappearing.
 */
export function fill(html: string, vars: Record<string, string | number> = {}, base = "./"): string {
  return html
    .split(BASE_TOKEN)
    .join(base)
    .replace(/\{\{\s*([\w.-]+)\s*\}\}/g, (m, k: string) => (k in vars ? escapeHtml(String(vars[k])) : m));
}
