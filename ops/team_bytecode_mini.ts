// The Mini's team bytecode, recorded (spec section 6, "unmodified"): the team contracts the Mini ran on (vault A's and
// vault B's allocators and the Equalize strategy on Base Sepolia; RR-A and RR-B on Lasna) against the standalone build
// of the team's pinned commit, immutables masked. It writes reports/team-bytecode-mini.json.
//
// Two checks per chain, both read-only:
//   1. script/verify_team_bytecode.sh with RPC_URL and DEPLOYMENT (forge script, eth_getCode at the fork's head):
//      its MATCH / DIFFER lines, code sizes and exit status are recorded as printed.
//   2. eth_getCode of every address at one recorded block (the head after step 1), compared here with the same
//      standalone artifacts (reports/tmp/team-out, which step 1 builds), immutables masked as the forge script does.
// The forge runs get FOUNDRY_OUT, FOUNDRY_CACHE_PATH and FOUNDRY_BROADCAST in a temporary folder, so they write nothing
// under out/, cache/ or broadcast/. Nothing is signed or sent.
//
// Usage:
//   npx tsx ops/team_bytecode_mini.ts [--base https://base-sepolia-rpc.publicnode.com] [--lasna https://lasna-rpc.rnk.dev]
//     [--out reports/team-bytecode-mini.json] [--forge-tmp <dir>]

import { spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { createPublicClient, http, keccak256, type Address, type Hex, type PublicClient } from "viem";

import { isMain } from "../tape/tapelib.ts";

export const SUBMODULE = "lib/morpho-vault-v2-reallocation";
export const VERIFY_SH = "script/verify_team_bytecode.sh";
export const TEAM_OUT = "reports/tmp/team-out";

/** The deployment keys the forge script reads, the team contract behind each, and its role in the Mini. */
export const ROLES: Record<string, { contract: string; role: string }> = {
  allocAC: { contract: "ReactiveAllocator", role: "vault A's allocator (the team's bot)" },
  allocB: { contract: "ReactiveAllocator", role: "vault B's allocator (Foresight's strategy)" },
  equalize: {
    contract: "EqualizeUtilizationsStrategy",
    role: "the team's Equalize strategy: vault A's plan, and the base plan ForesightStrategy wraps for vault B",
  },
  rrAC: { contract: "ReallocationReactive", role: "RR-A, vault A's scheduler" },
  rrB: { contract: "ReallocationReactive", role: "RR-B, vault B's scheduler" },
};

export type ForgeLine = { result: "MATCH" | "DIFFER"; contract: string; address: Address; codeSize: number };

/** The forge script's `console2.log` lines: "MATCH  <name> <address> <code length>". */
export function parseForgeLog(log: string): { lines: ForgeLine[]; allMatch: boolean } {
  const lines: ForgeLine[] = [];
  for (const l of log.split("\n")) {
    const m = /^\s*(MATCH|DIFFER)\s+(\w+)\s+(0x[0-9a-fA-F]{40})\s+(\d+)\s*$/.exec(l);
    if (m) lines.push({ result: m[1] as "MATCH" | "DIFFER", contract: m[2], address: m[3] as Address, codeSize: Number(m[4]) });
  }
  return { lines, allMatch: /all team contracts match the standalone build \(immutables masked\)/.test(log) };
}

/** The pin script/verify_team_bytecode.sh checks the submodule against. */
export function pinOf(sh: string): string {
  const m = /^PIN="([0-9a-f]{40})"$/m.exec(sh);
  if (!m) throw new Error(`${VERIFY_SH}: no PIN="<40 hex>" line`);
  return m[1];
}

/** Zeroes every immutable reference of a forge artifact's deployedBytecode in `code` (hex), as the forge script does. */
export function maskImmutables(code: Hex, refs: Record<string, { start: number; length: number }[]> | undefined): Hex {
  const b = Buffer.from(code.slice(2), "hex");
  for (const list of Object.values(refs ?? {})) {
    for (const r of list) b.fill(0, Math.min(r.start, b.length), Math.min(r.start + r.length, b.length));
  }
  return `0x${b.toString("hex")}` as Hex;
}

/** One deployed contract against its standalone artifact, immutables masked. */
export function compareCode(
  have: Hex,
  artifact: { deployedBytecode: { object: Hex; immutableReferences?: Record<string, { start: number; length: number }[]> } },
) {
  const refs = artifact.deployedBytecode.immutableReferences;
  const want = maskImmutables(artifact.deployedBytecode.object, refs);
  const got = maskImmutables(have, refs);
  return {
    codeSize: (have.length - 2) / 2,
    codeKeccak256: keccak256(have),
    maskedKeccak256: keccak256(got),
    standaloneMaskedKeccak256: keccak256(want),
    match: want.toLowerCase() === got.toLowerCase(),
  };
}

const sh = (cmd: string, args: string[], env?: NodeJS.ProcessEnv) => {
  const r = spawnSync(cmd, args, { encoding: "utf8", env: env ?? process.env, maxBuffer: 64 << 20 });
  return { status: r.status ?? -1, out: `${r.stdout ?? ""}${r.stderr ?? ""}` };
};

async function main() {
  const arg = (name: string, fallback?: string) => {
    const i = process.argv.indexOf(`--${name}`);
    return i >= 0 ? process.argv[i + 1] : fallback;
  };
  const chains = [
    { chain: "Base Sepolia", chainId: 84_532, rpc: arg("base", "https://base-sepolia-rpc.publicnode.com")!, deployment: "reports/deployments/mini-base.json" },
    { chain: "Lasna", chainId: 5_318_007, rpc: arg("lasna", "https://lasna-rpc.rnk.dev")!, deployment: "reports/deployments/mini-lasna.json" },
  ];
  const outPath = arg("out", "reports/team-bytecode-mini.json")!;
  const pin = pinOf(readFileSync(VERIFY_SH, "utf8"));
  const head = sh("git", ["-C", SUBMODULE, "rev-parse", "HEAD"]).out.trim();
  const dirty = sh("git", ["-C", SUBMODULE, "status", "--porcelain", "--untracked-files=no"]).out.trim();
  const own = arg("forge-tmp");
  const tmp = own ?? mkdtempSync(join(tmpdir(), "team-bytecode-"));
  const forgeEnv = {
    FOUNDRY_OUT: join(tmp, "out"),
    FOUNDRY_CACHE_PATH: join(tmp, "cache"),
    FOUNDRY_BROADCAST: join(tmp, "broadcast"),
  };
  const records = [];
  try {
    for (const c of chains) {
      const client = createPublicClient({ transport: http(c.rpc, { timeout: 60_000, retryCount: 5 }) }) as PublicClient;
      const got = await client.getChainId();
      if (got !== c.chainId) throw new Error(`${c.rpc}: chain id ${got}, expected ${c.chainId}`);
      const headBefore = Number(await client.getBlockNumber());
      const run = sh(VERIFY_SH, [], { ...process.env, ...forgeEnv, RPC_URL: c.rpc, DEPLOYMENT: c.deployment });
      const headAfter = Number(await client.getBlockNumber());
      const forge = parseForgeLog(run.out);
      process.stderr.write(`${c.chain}: ${VERIFY_SH} exit ${run.status}, ${forge.lines.length} lines\n`);
      const dep = JSON.parse(readFileSync(c.deployment, "utf8")) as Record<string, unknown>;
      const contracts = [];
      for (const [k, r] of Object.entries(ROLES)) {
        const a = dep[k];
        if (typeof a !== "string" || /^0x0{40}$/.test(a)) continue;
        const artPath = join(TEAM_OUT, `${r.contract}.sol`, `${r.contract}.json`);
        const code = (await client.getCode({ address: a as Address, blockNumber: BigInt(headAfter) })) ?? "0x";
        const cmp = compareCode(code as Hex, JSON.parse(readFileSync(artPath, "utf8")));
        const line = forge.lines.find((l) => l.address.toLowerCase() === a.toLowerCase());
        contracts.push({
          key: k,
          contract: r.contract,
          role: r.role,
          address: a,
          artifact: artPath,
          forge: line ? { result: line.result, codeSize: line.codeSize } : null,
          getCode: { block: headAfter, ...cmp },
          match: line?.result === "MATCH" && cmp.match && line.codeSize === cmp.codeSize,
        });
      }
      records.push({
        chain: c.chain,
        chainId: c.chainId,
        rpc: c.rpc,
        deployment: c.deployment,
        command: `RPC_URL=${c.rpc} DEPLOYMENT=${c.deployment} ${VERIFY_SH}`,
        /** Set by this script around that command; <tmp> is a temporary folder (removed afterwards unless --forge-tmp). */
        forgeEnv: Object.keys(forgeEnv).map((k) => `${k}=<tmp>/${k === "FOUNDRY_OUT" ? "out" : k === "FOUNDRY_CACHE_PATH" ? "cache" : "broadcast"}`),
        exitStatus: run.status,
        headBefore,
        headAfter,
        forgeLog: forge.lines.map((l) => `${l.result}  ${l.contract} ${l.address} ${l.codeSize}`),
        forgeAllMatch: forge.allMatch,
        contracts,
      });
    }
  } finally {
    if (!own) rmSync(tmp, { recursive: true, force: true });
  }
  const all = records.flatMap((r) => r.contracts);
  const ok = records.every((r) => r.exitStatus === 0 && r.forgeAllMatch) && all.every((x) => x.match) && head === pin && !dirty;
  const rec = {
    note:
      "Read-only check that the team contracts the Mini ran on are the team's pinned commit, unmodified (spec section 6): " +
      `each address's runtime code (eth_getCode) against the standalone build of ${SUBMODULE} at ${pin.slice(0, 7)} ` +
      "(its own foundry.toml), immutables masked. Two checks per chain: script/verify_team_bytecode.sh (forge script at " +
      "the RPC's head, between headBefore and headAfter) and eth_getCode at headAfter compared by ops/team_bytecode_mini.ts. " +
      "The forge runs had FOUNDRY_OUT, FOUNDRY_CACHE_PATH and FOUNDRY_BROADCAST in a temporary folder (nothing written " +
      "under out/, cache/ or broadcast/). Nothing was signed or sent.",
    created_utc: new Date().toISOString().replace(/\.\d{3}Z$/, "Z"),
    pin: { submodule: SUBMODULE, commit: pin, short: pin.slice(0, 7), head, clean: !dirty, matchesPin: head === pin },
    standaloneBuild: {
      by: VERIFY_SH,
      command: `forge build --root ${SUBMODULE} --out reports/tmp/team-out --cache-path reports/tmp/team-cache --skip test --skip script`,
      out: TEAM_OUT,
    },
    commands: ["npx tsx ops/team_bytecode_mini.ts", ...records.map((r) => r.command)],
    chains: records,
    summary: { contracts: all.length, match: all.filter((x) => x.match).length, allMatch: ok },
  };
  writeFileSync(outPath, `${JSON.stringify(rec, null, 1)}\n`);
  process.stdout.write(
    records
      .map((r) => `${r.chain} (blocks ${r.headBefore}..${r.headAfter}):\n${r.contracts.map((x) => `  ${x.match ? "MATCH " : "DIFFER"} ${x.key} ${x.contract} ${x.address} ${x.getCode.codeSize} bytes`).join("\n")}`)
      .join("\n") + `\n${rec.summary.match} of ${rec.summary.contracts} match; wrote ${outPath}\n`,
  );
  if (!ok) process.exitCode = 1;
}

if (isMain(import.meta.url)) {
  main().catch((e) => {
    console.error(e);
    process.exit(2);
  });
}
