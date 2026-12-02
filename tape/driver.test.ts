import { spawn, spawnSync, type ChildProcess } from "node:child_process";
import { join } from "node:path";
import { createPublicClient, createWalletClient, http, type Address } from "viem";
import { afterAll, beforeAll, describe, expect, it } from "vitest";

import { TAPE_DRIVER_ABI, dueAt, pendingItems, runDriver, takeBatch, type ChainState } from "./driver.ts";
import { mergeItems, readEncoded } from "./encode_frames.ts";
import { artifactsPresent, deployLab } from "./lab_anvil.ts";

const TAPE = join("tape/fixtures/synthetic", "encoded.hex");
const tape = readEncoded(TAPE);

const state = (o: Partial<ChainState> = {}): ChainState => ({
  isOpen: true,
  tapeId: tape.open.tapeId,
  nextSeq: 0n,
  nextTickNo: 1n,
  openedAt: 1_000_000n,
  clockOffset: 0n,
  fromTime: tape.open.fromTime,
  paceSpeed: 0,
  ...o,
});

describe("driver schedule", () => {
  it("is due at openedAt + clockOffset + (tapeTime - fromTime) / speed", () => {
    const items = mergeItems(tape);
    const f = items.find((i) => i.kind === "frame")!;
    const dt = Number((f as { frame: { tapeTime: bigint } }).frame.tapeTime - tape.open.fromTime);
    expect(dueAt(f, state(), 1)).toBe(1_000_000 + dt);
    expect(dueAt(f, state({ clockOffset: 50n }), 2)).toBe(1_000_050 + dt / 2);
    expect(dueAt(f, state({ paceSpeed: 1 }), 10)).toBe(1_000_000 + dt); // on-chain pacing wins
    expect(dueAt(f, state(), 0)).toBe(0); // as fast as possible
  });

  it("resumes from the chain's nextSeq and nextTickNo", () => {
    const all = mergeItems(tape);
    const left = pendingItems(tape, state({ nextSeq: 100n, nextTickNo: 10n }));
    expect(left.length).toBe(all.length - 100 - 9);
    const first = left[0];
    expect(first.kind === "frame" ? first.frame.seq >= 100n : first.tick.tickNo >= 10n).toBe(true);
  });

  it("batches within the item and gas budgets, but always moves", () => {
    const items = mergeItems(tape);
    expect(takeBatch(items, items.length, 20, 1e9).length).toBe(20);
    expect(takeBatch(items, 3, 20, 1e9).length).toBe(3);
    expect(takeBatch(items, items.length, 20, 1).length).toBe(1);
  });
});

/* ------------------------------------------------------------------------------------------ anvil end to end */

const hasAnvil = spawnSync("anvil", ["--version"]).status === 0;
const ready = hasAnvil && artifactsPresent();
const port = 18_545 + Math.floor(Math.random() * 1000);
const rpc = `http://127.0.0.1:${port}`;
let anvil: ChildProcess | undefined;
let from: Address;
let driver: Address;

describe.skipIf(!ready)("driver.ts on anvil (synthetic fixture, 921 frames, 90 ticks)", () => {
  beforeAll(async () => {
    anvil = spawn("anvil", ["--port", String(port), "--silent", "--gas-limit", "100000000"], { stdio: "ignore" });
    const pc = createPublicClient({ transport: http(rpc) });
    for (let i = 0; i < 100; i++) {
      try {
        await pc.getChainId();
        break;
      } catch {
        await new Promise((r) => setTimeout(r, 100));
      }
    }
    // anvil's unlocked dev account: no key is handled here.
    [from] = (await createWalletClient({ transport: http(rpc) }).getAddresses()) as Address[];
    driver = (await deployLab(rpc, from)).driver;
  }, 120_000);

  afterAll(() => {
    anvil?.kill();
  });

  it("opens, stops after 400 items, resumes from on-chain state, and closes with the committed hash", async () => {
    const quiet = () => {};
    const pollMs = 20;
    const first = await runDriver({ rpc, driver, tape, speed: 0, from, open: true, maxItems: 400, log: quiet, pollMs });
    expect(first.applied).toBe(400);
    expect(first.done).toBe(false);
    expect(Number(first.state.nextSeq) + Number(first.state.nextTickNo) - 1).toBe(400);

    const second = await runDriver({ rpc, driver, tape, speed: 0, from, close: true, log: quiet, pollMs });
    expect(second.done).toBe(true);
    expect(second.applied).toBe(921 + 90 - 400);
    expect(second.closed?.hashMatches).toBe(true);
    expect(second.state.nextSeq).toBe(921n);
    expect(second.state.nextTickNo).toBe(91n);
    expect(second.state.isOpen).toBe(false);

    const pc = createPublicClient({ transport: http(rpc) });
    const logCount = await pc.readContract({ address: driver, abi: TAPE_DRIVER_ABI, functionName: "logCount" });
    expect(logCount).toBe(1427n);

    // A third run sees the tape already played and does nothing.
    const third = await runDriver({ rpc, driver, tape, speed: 0, from, open: true, log: quiet, pollMs });
    expect(third.applied).toBe(0);
    expect(third.done).toBe(true);
  }, 300_000);
});
