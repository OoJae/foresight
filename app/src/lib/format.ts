// Formatting and links. Numbers always carry their unit.

import type { ChainInfo } from "./site-data.ts";

export function pct(fraction: number | null | undefined, digits = 1): string {
  if (fraction === null || fraction === undefined || !Number.isFinite(fraction)) return "n/a";
  return `${(fraction * 100).toFixed(digits)}%`;
}

/** Signed basis points with a true minus sign: "+12.3 bp", "−4.0 bp", "0.0 bp". */
export function bp(v: number | null | undefined, digits = 1): string {
  if (v === null || v === undefined || !Number.isFinite(v)) return "n/a";
  const s = Math.abs(v).toFixed(digits);
  if (Number(s) === 0) return `${(0).toFixed(digits)} bp`;
  return `${v > 0 ? "+" : "−"}${s} bp`;
}

/** Wei to a token amount with up to `digits` decimals ("12.34 REACT"). Negative = unknown. */
export function tokens(wei: bigint, symbol: string, digits = 3): string {
  if (wei < 0n) return "unknown";
  const unit = 10n ** 18n;
  const whole = wei / unit;
  const frac = wei % unit;
  const f = (frac * 10n ** BigInt(digits)) / unit;
  const fs = digits > 0 ? `.${f.toString().padStart(digits, "0")}`.replace(/\.?0+$/, "") : "";
  return `${whole.toLocaleString("en-US")}${fs} ${symbol}`;
}

export function shortHex(h: string, head = 10, tail = 4): string {
  return h.length > head + tail + 1 ? `${h.slice(0, head)}…${h.slice(-tail)}` : h;
}

export function txUrl(chain: ChainInfo, tx: string): string {
  return `${chain.explorer}/tx/${tx}`;
}

export function addressUrl(chain: ChainInfo, address: string): string {
  return `${chain.explorer}/address/${address}`;
}

/** Thousands separators for block numbers and counts. */
export function int(v: bigint | number | string): string {
  const s = typeof v === "string" ? v : v.toString();
  return /^-?\d+$/.test(s) ? BigInt(s).toLocaleString("en-US") : s;
}
