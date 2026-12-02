// Generates a small, deterministic SYNTHETIC tape in the exact tape/SCHEMA.md format, for the lab's tests:
//   tape/fixtures/<name>/{manifest.json, logs.jsonl, truth.jsonl, redemptions.jsonl}
//
// It is NOT mainnet data. It simulates three Morpho Blue WETH markets (M1, M2, L) and Aave WETH for two hours of
// 12-second blocks with a supply run (L, then M1, locked at >= 99%), a 50-log burst transaction, a liquidation with
// bad debt, high crunch rates (so the interest true-up fires) and a recovery. Logs follow Morpho's real layouts
// (AccrueInterest before an action when time has passed; Withdraw/Borrow carry `caller` in data word 0) and truth
// rows are the exact mirror state at each 80 s boundary, so the mirror rules hold to the wei.
//
// Usage: npx tsx tape/make_fixture.ts [name=synthetic] [seed=7]

import { createHash } from "node:crypto";
import { mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { encodeAbiParameters, keccak256, pad, toBytes, toHex, type Hex } from "viem";

import { MASK_128, TOPIC, isMain, mulberry32, type Manifest, type RawLog, type Role, type TruthRow } from "./tapelib.ts";

const WAD = 10n ** 18n;
const RAY = 10n ** 27n;
const YEAR = 31_536_000n;
const ETH = WAD;

interface Mkt {
  role: Role;
  id: Hex;
  tsa: bigint;
  tss: bigint;
  tba: bigint;
  tbs: bigint;
  lastUpdate: number;
  fee: bigint;
}

const enc = (types: string[], values: unknown[]): Hex =>
  encodeAbiParameters(
    types.map((t) => ({ type: t })),
    values as never,
  );
const addrTopic = (a: Hex): Hex => pad(a, { size: 32 });

export function makeFixture(name = "synthetic", seed = 7, outRoot = "tape/fixtures"): string {
  const rnd = mulberry32(seed);
  const between = (lo: number, hi: number) => lo + (hi - lo) * rnd();
  const eth = (x: number) => (BigInt(Math.round(x * 1e6)) * ETH) / 1_000_000n;

  const B0 = 24_000_000;
  const T0 = 1_776_538_800; // block B0 timestamp = fromTime (the snapshot block, before the first tape block)
  const BLOCKS = 600; // 2 hours of 12 s blocks
  const TICK = 80;
  const morpho: Hex = "0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb";
  const aavePool: Hex = "0x87870Bca3F3fD6335C3F4ce8392D69350B4fA4E2";
  const weth: Hex = "0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2";
  const RF_BPS = 1500n;

  const mk = (role: Role, tsaEth: number, u: number): Mkt => {
    const tsa = eth(tsaEth);
    const tba = (tsa * BigInt(Math.round(u * 1e6))) / 1_000_000n;
    return {
      role,
      id: keccak256(toBytes(`foresight-fixture/${name}/${role}`)),
      tsa,
      tss: tsa * 1_000_000n,
      tba,
      tbs: tba * 1_000_000n,
      lastUpdate: T0 - 30,
      fee: 0n,
    };
  };
  const markets: Mkt[] = [mk("M1", 40_100, 0.902), mk("M2", 28_200, 0.897), mk("L", 1_172, 0.882)];
  const [M1, M2, L] = markets;

  // Borrow rate per second (WAD): 3%/yr up to u = 0.9, then linear to 200%/yr at u = 1 (a synthetic stress curve).
  const rateOf = (m: Mkt): bigint => {
    const u = m.tsa === 0n ? 0n : (m.tba * WAD) / m.tsa;
    const base = (3n * WAD) / 100n;
    const kink = (9n * WAD) / 10n;
    const annual = u <= kink ? base : base + ((u - kink) * ((197n * WAD) / 100n)) / (WAD / 10n);
    return annual / YEAR;
  };
  const free = (m: Mkt) => (m.tsa > m.tba ? m.tsa - m.tba : 0n);

  let aaveU = 0.89;
  const aaveRates = (u: number) => {
    const vbrAnnual = u <= 0.92 ? 0.025 + (u / 0.92) * 0.01 : 0.035 + ((u - 0.92) / 0.08) * 0.8;
    const vbr = (BigInt(Math.round(vbrAnnual * 1e9)) * RAY) / 1_000_000_000n;
    const lr = (vbr * BigInt(Math.round(u * 1e9)) * (10_000n - RF_BPS)) / (1_000_000_000n * 10_000n);
    return { lr, vbr };
  };

  const logs: RawLog[] = [];
  const truth: TruthRow[] = [];
  const redemptions: { t: number; assets: string }[] = [];
  let txCounter = 0;

  const snapshot = (t: number, block: number): TruthRow => {
    const { lr, vbr } = aaveRates(aaveU);
    const row: TruthRow = { t, block, markets: {}, aave: { liquidityRate: lr.toString(), variableBorrowRate: vbr.toString(), u: aaveU } };
    for (const m of markets) {
      row.markets[m.id] = {
        tsa: m.tsa.toString(),
        tss: m.tss.toString(),
        tba: m.tba.toString(),
        tbs: m.tbs.toString(),
        lastUpdate: m.lastUpdate,
        fee: m.fee.toString(),
      };
    }
    return row;
  };

  const caller: Hex = "0x9999999999999999999999999999999999999901";
  const someone = (k: number): Hex => toHex(BigInt(0x1000 + k), { size: 20 });

  for (let b = 0; b <= BLOCKS; b++) {
    const block = B0 + b;
    const ts = T0 + 12 * b;
    if (b === 0) {
      truth.push(snapshot(T0, B0));
      continue;
    }
    // Tick boundaries strictly before this block's time: snapshot the state after the previous block.
    while (truth.length > 0 && truth[truth.length - 1].t + TICK < ts) {
      const t = truth[truth.length - 1].t + TICK;
      truth.push(snapshot(t, B0 + Math.floor((t - T0) / 12)));
    }
    const rel = ts - T0;
    let logIndex = Math.floor(between(0, 40));
    let txIndex = Math.floor(between(0, 10));

    const txs: ((push: (l: Omit<RawLog, "blockNumber" | "blockTimestamp" | "txHash" | "txIndex" | "logIndex">) => void) => void)[] = [];

    const accrue = (m: Mkt, push: (l: Omit<RawLog, "blockNumber" | "blockTimestamp" | "txHash" | "txIndex" | "logIndex">) => void) => {
      const dt = BigInt(ts - m.lastUpdate);
      if (dt <= 0n) return;
      const rate = rateOf(m);
      const interest = (m.tba * rate * dt) / WAD;
      m.tba += interest;
      m.tsa += interest;
      m.lastUpdate = ts;
      push({ address: morpho, topics: [TOPIC.ACCRUE, m.id], data: enc(["uint256", "uint256", "uint256"], [rate, interest, 0n]) });
    };
    type Push = Parameters<typeof accrue>[1];
    const supply = (m: Mkt, a: bigint, push: Push, who = someone(1)) => {
      accrue(m, push);
      const sh = (a * (m.tss + 1_000_000n)) / (m.tsa + 1n);
      m.tsa += a;
      m.tss += sh;
      push({ address: morpho, topics: [TOPIC.SUPPLY, m.id, addrTopic(caller), addrTopic(who)], data: enc(["uint256", "uint256"], [a, sh]) });
    };
    const withdraw = (m: Mkt, a: bigint, push: Push, who = someone(2)) => {
      accrue(m, push);
      if (a > free(m)) a = free(m);
      if (a === 0n) return;
      const sh = (a * (m.tss + 1_000_000n) + m.tsa) / (m.tsa + 1n);
      m.tsa -= a;
      m.tss -= sh > m.tss ? m.tss : sh;
      push({ address: morpho, topics: [TOPIC.WITHDRAW, m.id, addrTopic(who), addrTopic(who)], data: enc(["address", "uint256", "uint256"], [caller, a, sh]) });
    };
    const borrow = (m: Mkt, a: bigint, push: Push, who = someone(3)) => {
      accrue(m, push);
      if (a > free(m)) a = free(m);
      if (a === 0n) return;
      const sh = (a * (m.tbs + 1_000_000n) + m.tba) / (m.tba + 1n);
      m.tba += a;
      m.tbs += sh;
      push({ address: morpho, topics: [TOPIC.BORROW, m.id, addrTopic(who), addrTopic(who)], data: enc(["address", "uint256", "uint256"], [caller, a, sh]) });
    };
    const repay = (m: Mkt, a: bigint, push: Push, who = someone(4)) => {
      accrue(m, push);
      if (a > m.tba) a = m.tba;
      const sh = (a * (m.tbs + 1_000_000n)) / (m.tba + 1n);
      m.tba -= a;
      m.tbs -= sh > m.tbs ? m.tbs : sh;
      push({ address: morpho, topics: [TOPIC.REPAY, m.id, addrTopic(caller), addrTopic(who)], data: enc(["uint256", "uint256"], [a, sh]) });
    };
    const liquidate = (m: Mkt, repaid: bigint, bad: bigint, push: Push) => {
      accrue(m, push);
      m.tba = m.tba > repaid ? m.tba - repaid : 0n;
      m.tba -= bad;
      m.tsa -= bad;
      push({
        address: morpho,
        topics: [TOPIC.LIQUIDATE, m.id, addrTopic(caller), addrTopic(someone(9))],
        data: enc(["uint256", "uint256", "uint256", "uint256", "uint256"], [repaid, repaid * 1_000_000n, repaid + repaid / 20n, bad, bad * 1_000_000n]),
      });
    };
    const aave = (push: Push) => {
      const { lr, vbr } = aaveRates(aaveU);
      push({
        address: aavePool,
        topics: [TOPIC.AAVE_RDU, addrTopic(weth)],
        data: enc(["uint256", "uint256", "uint256", "uint256", "uint256"], [lr, 0n, vbr, RAY + BigInt(b) * 10n ** 20n, RAY + BigInt(b) * 3n * 10n ** 20n]),
      });
    };

    // ---- Aave u path: drift, then the crunch (>= 99% at ~35 min), then recovery.
    if (rel < 1500) aaveU = Math.min(0.92, Math.max(0.885, aaveU + between(-0.002, 0.0022)));
    else if (rel < 2100) aaveU = Math.min(0.995, aaveU + between(0.003, 0.009));
    else if (rel < 5400) aaveU = Math.min(1.0, Math.max(0.985, aaveU + between(-0.003, 0.004)));
    else aaveU = Math.max(0.93, aaveU - between(0.0, 0.004));
    if (rnd() < 0.55) txs.push(aave);

    // ---- background noise on all three markets.
    const pick = rnd();
    const m = pick < 0.45 ? M1 : pick < 0.8 ? M2 : L;
    const big = m === L ? 25 : 300;
    if (rnd() < 0.4) {
      const k = rnd();
      const a = eth(between(0.05, big));
      if (k < 0.3) txs.push((p) => supply(m, a, p));
      else if (k < 0.55) txs.push((p) => withdraw(m, a < free(m) / 3n ? a : free(m) / 3n, p));
      else if (k < 0.78) txs.push((p) => borrow(m, a < free(m) / 4n ? a : free(m) / 4n, p));
      else txs.push((p) => repay(m, a, p));
    }

    // ---- the run on L (33 to 50 min): withdrawals drain it; borrowers take what appears. L stays >= 99% to 80 min.
    if (rel >= 2000 && rel < 3000 && rnd() < 0.7) {
      txs.push((p) => withdraw(L, eth(between(2, 25)), p, someone(20)));
      if (rnd() < 0.25) txs.push((p) => borrow(L, free(L) / 2n, p, someone(21)));
    }
    if (rel >= 3000 && rel < 4800 && free(L) > L.tsa / 400n && rnd() < 0.8) {
      txs.push((p) => withdraw(L, free(L) - L.tsa / 1000n, p, someone(22)));
    }
    // ---- the run on M1 (45 to 60 min).
    if (rel >= 2700 && rel < 3600 && rnd() < 0.6) {
      txs.push((p) => withdraw(M1, eth(between(200, 2500)), p, someone(23)));
    }
    if (rel >= 3600 && rel < 4800 && free(M1) > M1.tsa / 300n && rnd() < 0.7) {
      txs.push((p) => withdraw(M1, free(M1) - M1.tsa / 800n, p, someone(24)));
    }
    // ---- the 50-log burst (a curator reallocating in one transaction, plus an Aave update). It is the block's first
    // transaction, so each market accrues inside it.
    if (b === 250) {
      txs.unshift((p) => {
        for (let i = 0; i < 23; i++) {
          withdraw(M2, eth(between(1, 5)), p, someone(30));
          supply(i % 2 === 0 ? M1 : L, eth(between(1, 5)), p, someone(31));
        }
        aave(p);
        // 23 withdrawals + 23 supplies + 3 AccrueInterest + 1 Aave = 50 logs
      });
    }
    // ---- a liquidation with bad debt on M2 (none happened on KelpDAO; this exercises the path).
    if (b === 300) txs.push((p) => liquidate(M2, eth(2), eth(0.3), p));
    // ---- recovery (80 min on).
    if (rel >= 4800 && rnd() < 0.6) {
      txs.push((p) => supply(L, eth(between(5, 40)), p, someone(40)));
      if (rnd() < 0.5) txs.push((p) => supply(M1, eth(between(500, 3000)), p, someone(41)));
      if (rnd() < 0.3) txs.push((p) => repay(M2, eth(between(10, 200)), p, someone(42)));
    }
    // ---- the depositor tape: redemptions of the "most exposed vault" (scaled later by the encoder).
    if (rnd() < 0.03 || b === 251 || b === 260 || b === 330) {
      redemptions.push({ t: ts, assets: eth(between(20, 600)).toString() });
    }

    for (const tx of txs) {
      const txHash = keccak256(toBytes(`${name}/tx/${txCounter++}`));
      const before = logs.length;
      tx((l) => {
        logs.push({ blockNumber: block, blockTimestamp: ts, txHash, txIndex, logIndex: logIndex++, ...l });
      });
      if (logs.length > before) {
        txIndex += 1 + Math.floor(between(0, 3));
        logIndex += Math.floor(between(0, 6));
      }
    }
  }
  // Remaining boundaries up to the last block.
  const lastTs = T0 + 12 * BLOCKS;
  while (truth[truth.length - 1].t + TICK <= lastTs) {
    const t = truth[truth.length - 1].t + TICK;
    truth.push(snapshot(t, B0 + Math.floor((t - T0) / 12)));
  }

  for (const m of markets) if (m.tsa > MASK_128) throw new Error("overflow");

  const dir = join(outRoot, name);
  mkdirSync(dir, { recursive: true });
  const logsText = logs.map((l) => JSON.stringify(l)).join("\n") + "\n";
  const truthText = truth.map((r) => JSON.stringify(r)).join("\n") + "\n";
  const sha = (s: string) => createHash("sha256").update(s).digest("hex");
  const manifest: Manifest = {
    tape: `fixture-${name}`,
    chainId: 1,
    fromBlock: B0 + 1,
    toBlock: B0 + BLOCKS,
    fromTime: T0,
    toTime: lastTs,
    morpho,
    markets: markets.map((m) => ({
      role: m.role,
      id: m.id,
      lltv: m.role === "M1" ? "965000000000000000" : "945000000000000000",
      loanToken: weth,
      collateralToken: m.role === "M2" ? "0xCd5fE23C85820F7B72D0926FC9b05b43E359b7ee" : "0x7f39C581F595B53c5cb19bD0b3f8dA6c935E2Ca0",
    })),
    aave: { pool: aavePool, asset: "WETH", reserve: weth, reserveFactorBps: Number(RF_BPS) },
    tickSeconds: TICK,
    sha256: { logs: sha(logsText), truth: sha(truthText) },
  };
  writeFileSync(join(dir, "manifest.json"), JSON.stringify(manifest, null, 2) + "\n");
  writeFileSync(join(dir, "logs.jsonl"), logsText);
  writeFileSync(join(dir, "truth.jsonl"), truthText);
  writeFileSync(join(dir, "redemptions.jsonl"), redemptions.map((r) => JSON.stringify(r)).join("\n") + "\n");
  return dir;
}

if (isMain(import.meta.url)) {
  const name = process.argv[2] ?? "synthetic";
  const seed = Number(process.argv[3] ?? 7);
  const dir = makeFixture(name, seed);
  console.log(`wrote ${dir}`);
}
