import { spawn, spawnSync, type ChildProcess } from "node:child_process";
import { createCipheriv, pbkdf2Sync, randomBytes, scryptSync } from "node:crypto";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { PassThrough } from "node:stream";
import {
  bytesToHex,
  createPublicClient,
  createTestClient,
  createWalletClient,
  http,
  keccak256,
  parseAbi,
  parseEther,
  type Address,
  type Hex,
  type LocalAccount,
} from "viem";
import { privateKeyToAccount } from "viem/accounts";
import { afterAll, beforeAll, describe, expect, it } from "vitest";

import {
  ENV_KEY_REFUSED,
  O4_USAGE,
  RAW_KEY_FLAG,
  TAPE_DRIVER_ABI,
  USAGE,
  decryptKeystore,
  dueAt,
  keystoreAccount,
  keystorePath,
  parseArgs,
  pendingItems,
  promptHidden,
  redactHex,
  runDriver,
  shownName,
  takeBatch,
  type ChainState,
} from "./driver.ts";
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

/* ------------------------------------------------------------------------------- keystore signer (--account) */

/**
 * A throwaway Web3 secret-storage v3 keystore for a fresh random key, written the way geth and foundry write one (the
 * test's own encryptor, independent of the driver's decryptor). Small KDF costs keep the test fast.
 */
function throwawayKeystore(password: string, kdf: "scrypt" | "pbkdf2" = "scrypt", withAddress = false) {
  const key = randomBytes(32);
  const salt = randomBytes(32);
  const iv = randomBytes(16);
  const dk =
    kdf === "scrypt"
      ? scryptSync(Buffer.from(password, "utf8"), salt, 32, { N: 1024, r: 8, p: 1 })
      : pbkdf2Sync(Buffer.from(password, "utf8"), salt, 1000, 32, "sha256");
  const c = createCipheriv("aes-128-ctr", dk.subarray(0, 16), iv);
  const ciphertext = Buffer.concat([c.update(key), c.final()]);
  const mac = keccak256(Buffer.concat([dk.subarray(16, 32), ciphertext])).slice(2);
  const kdfparams =
    kdf === "scrypt"
      ? { dklen: 32, n: 1024, r: 8, p: 1, salt: salt.toString("hex") }
      : { dklen: 32, c: 1000, prf: "hmac-sha256", salt: salt.toString("hex") };
  const address = privateKeyToAccount(bytesToHex(key)).address;
  const json = {
    crypto: { cipher: "aes-128-ctr", cipherparams: { iv: iv.toString("hex") }, ciphertext: ciphertext.toString("hex"), kdf, kdfparams, mac },
    id: "00000000-0000-4000-8000-000000000000",
    version: 3,
    ...(withAddress ? { address: address.slice(2).toLowerCase() } : {}),
  };
  return { json, key: bytesToHex(key), address };
}

/** A fake terminal: a TTY stdin in raw mode (recorded) and a stderr that keeps what was written. */
function fakeTty(isTTY = true) {
  const input = Object.assign(new PassThrough(), {
    isTTY,
    raw: [] as boolean[],
    setRawMode(r: boolean) {
      input.raw.push(r);
      return input;
    },
  });
  let written = "";
  const output = new PassThrough();
  output.on("data", (d) => (written += d.toString()));
  return { io: { input, output }, input, written: () => written };
}

describe("driver keystore signer (foundry --account; no key from the environment)", () => {
  const dir = mkdtempSync(join(tmpdir(), "driver-keystore-"));
  afterAll(() => rmSync(dir, { recursive: true, force: true }));

  it("decrypts a scrypt and a pbkdf2 keystore to the key they hold", async () => {
    for (const kdf of ["scrypt", "pbkdf2"] as const) {
      const ks = throwawayKeystore("correct horse", kdf);
      const key = await decryptKeystore(JSON.stringify(ks.json), "correct horse");
      expect(bytesToHex(key)).toBe(ks.key);
    }
    // geth's older files name the section "Crypto".
    const geth = throwawayKeystore("correct horse", "pbkdf2");
    const { crypto: section, ...rest } = geth.json;
    expect(bytesToHex(await decryptKeystore({ ...rest, Crypto: section }, "correct horse"))).toBe(geth.key);
    // A password typed with a compatibility character (U+212B) opens a keystore made from its NFKC form (U+00C5).
    const nfkc = throwawayKeystore("\u00c5ngstr\u00f6m");
    expect(bytesToHex(await decryptKeystore(nfkc.json, "\u212bngstr\u00f6m"))).toBe(nfkc.key);
  });

  it("refuses a wrong password, a tampered ciphertext and unsupported formats, without echoing the key or password", async () => {
    const ks = throwawayKeystore("correct horse");
    const wrong = await decryptKeystore(ks.json, "wrong horse").catch((e: Error) => e.message);
    expect(wrong).toBe("keystore: wrong password (MAC mismatch)");
    const tampered = structuredClone(ks.json);
    tampered.crypto.ciphertext = (tampered.crypto.ciphertext[0] === "0" ? "1" : "0") + tampered.crypto.ciphertext.slice(1);
    await expect(decryptKeystore(tampered, "correct horse")).rejects.toThrow(/MAC mismatch/);
    await expect(decryptKeystore({ ...ks.json, version: 1 }, "correct horse")).rejects.toThrow(/v3/);
    const cbc = structuredClone(ks.json);
    cbc.crypto.cipher = "aes-128-cbc";
    await expect(decryptKeystore(cbc, "correct horse")).rejects.toThrow(/aes-128-ctr/);
    for (const msg of [wrong]) {
      expect(msg).not.toContain(ks.key.slice(2));
      expect(msg).not.toContain("correct horse");
    }
  });

  it("reads ~/.foundry/keystores/<name> (a bare name only), prompts for the password, and checks a stored address", async () => {
    const ks = throwawayKeystore("pw-1", "scrypt", true);
    writeFileSync(join(dir, "throwaway"), JSON.stringify(ks.json));
    const questions: string[] = [];
    const acct = await keystoreAccount("throwaway", {
      dir,
      prompt: async (q) => {
        questions.push(q);
        return "pw-1";
      },
    });
    expect(acct.address).toBe(ks.address);
    expect(questions).toEqual(["Enter keystore password for throwaway: "]);
    expect(Object.values(acct).some((v) => typeof v === "string" && v.includes(ks.key.slice(2)))).toBe(false);

    const other = throwawayKeystore("pw-2");
    writeFileSync(join(dir, "mismatch"), JSON.stringify({ ...other.json, address: ks.address.slice(2) }));
    await expect(keystoreAccount("mismatch", { dir, prompt: async () => "pw-2" })).rejects.toThrow(/not the file's/);
    await expect(keystoreAccount("absent", { dir, prompt: async () => "x" })).rejects.toThrow(/no keystore .*cast wallet list/);
    expect(() => keystorePath("../deployer", dir)).toThrow(/not a path/);
    expect(() => keystorePath("/etc/passwd", dir)).toThrow(/not a path/);
    expect(keystorePath("deployer", dir)).toBe(join(dir, "deployer"));
  });

  it.skipIf(spawnSync("cast", ["--version"]).status !== 0)(
    "decrypts the keystore foundry's own cast wallet new writes (a throwaway key in a temp folder)",
    async () => {
      // Two arguments (an existing folder and a name): cast writes there, never to ~/.foundry/keystores.
      const r = spawnSync("cast", ["wallet", "new", dir, "cast-made", "--unsafe-password", "pw-cast"], { encoding: "utf8" });
      expect(r.status).toBe(0);
      // cast prints the address alone on stdout when it is not a terminal ("Address: 0x…" on stderr).
      const addr = /(0x[0-9a-fA-F]{40})/.exec(`${r.stdout}\n${r.stderr}`)?.[1];
      expect(addr).toBeDefined();
      const acct = await keystoreAccount("cast-made", { dir, prompt: async () => "pw-cast" });
      expect(acct.address).toBe(addr);
    },
    30_000,
  );

  it("prompts with hidden input: nothing echoed, Backspace deletes, raw mode restored; Ctrl-C aborts; no TTY refused", async () => {
    const t = fakeTty();
    const p = promptHidden("Enter keystore password for deployer: ", t.io);
    t.input.write("se");
    t.input.write("cret\u007f");
    t.input.write("t\u001b[A\r");
    expect(await p).toBe("secret");
    expect(t.written()).toBe("Enter keystore password for deployer: \n");
    expect(t.input.raw).toEqual([true, false]);

    const c = fakeTty();
    const aborted = promptHidden("pw: ", c.io);
    c.input.write("abc\u0003");
    await expect(aborted).rejects.toThrow(/aborted/);
    expect(c.input.raw).toEqual([true, false]);

    await expect(promptHidden("pw: ", fakeTty(false).io)).rejects.toThrow(/needs a terminal/);
  });

  it("refuses TAPE_DRIVER_PK and raw-key flags, and parses --account", () => {
    const base = ["--rpc", "http://127.0.0.1:8545", "--driver", "0x69c1d8B847Cb3BE53f2EB0457e3617829ac45583", "--tape", "x.hex"];
    expect(() => parseArgs([...base, "--account", "deployer"], { TAPE_DRIVER_PK: "0x01" })).toThrow(ENV_KEY_REFUSED);
    expect(() => parseArgs([...base, "--from", "0x69c1d8B847Cb3BE53f2EB0457e3617829ac45583"], { TAPE_DRIVER_PK: "" })).toThrow(
      /TAPE_DRIVER_PK is set/,
    );
    expect(() => parseArgs([...base, "--private-key", "0x01"], {})).toThrow(/refused.*--account deployer/);
    expect(() => parseArgs([...base, "--account", "../x"], {})).toThrow(/not a path/);
    expect(() => parseArgs([...base, "--account"], {})).toThrow(/needs a value/);
    expect(() =>
      parseArgs([...base, "--account", "deployer", "--from", "0x69c1d8B847Cb3BE53f2EB0457e3617829ac45583"], {}),
    ).toThrow(/not both/);
    const { opts, accountName } = parseArgs([...base, "--speed", "1", "--open", "--close", "--account", "deployer"], {});
    expect(accountName).toBe("deployer");
    expect(opts).toMatchObject({ speed: 1, open: true, close: true });
    expect("privateKey" in opts).toBe(false);
  });

  /* Throwaway values only: a made-up 32-byte hex string and the well-known public test mnemonic. */
  const FAKE_KEY = `0x${"5e".repeat(32)}`;
  const FAKE_SEED = "test test test test test test test test test test test junk";
  const base = ["--rpc", "http://127.0.0.1:8545", "--driver", "0x69c1d8B847Cb3BE53f2EB0457e3617829ac45583", "--tape", "x.hex"];
  /** The error message of `parseArgs(argv)`, which must throw. */
  const errorOf = (argv: string[]): string => {
    try {
      parseArgs(argv, {});
    } catch (e) {
      return (e as Error).message;
    }
    throw new Error("parseArgs did not throw");
  };
  /** Nothing of the value leaks: not the value, not a 6-character piece of it. */
  const expectUnshown = (msg: string, value: string) => {
    expect(msg).not.toContain(value);
    for (let i = 0; i + 6 <= value.length; i += 3) expect(msg).not.toContain(value.slice(i, i + 6));
  };

  it("refuses every raw-key flag in any letter case, as --flag value and --flag=value, without showing the value", () => {
    const spellings = [
      "--private-key",
      "--PRIVATE-KEY",
      "--Private-Key",
      "--private_key",
      "--PRIVATE_KEY",
      "--privatekey",
      "--PrivateKey",
      "--private-keys",
      "--private-key-path",
      "--pk",
      "--PK",
      "--Pk",
      "-pk",
      "--key",
      "--KEY",
      "--keys",
      "--key-file",
      "--mnemonic",
      "--MNEMONIC",
      "--Mnemonic",
      "--mnemonics",
      "--mnemonic-index",
      "--mnemonic_passphrase",
    ];
    for (const flag of spellings) {
      for (const value of [FAKE_KEY, FAKE_SEED]) {
        for (const argv of [
          [...base, flag, value],
          [...base, `${flag}=${value}`],
          [flag, value, ...base],
          [`${flag}=${value}`, ...base],
        ]) {
          const msg = errorOf(argv);
          expect(msg).toBe(
            `${flag} is refused (its value is not shown): keys come only from a foundry keystore (--account deployer)`,
          );
          expectUnshown(msg, value);
        }
      }
      expect(errorOf([...base, `${flag}=`])).toMatch(/is refused/);
      expect(errorOf([...base, flag])).toMatch(/is refused/);
    }
    // Names that merely start alike are not raw-key flags (they are unknown arguments, still shown without a value).
    for (const flag of ["--keystore", "--pkey", "--monkey", "--private"]) {
      const msg = errorOf([...base, `${flag}=${FAKE_KEY}`]);
      expect(msg).toMatch(new RegExp(`^unknown argument ${flag} \\(its value is not shown\\)`));
      expectUnshown(msg, FAKE_KEY);
    }
  });

  it("shows no value in any argument error: after '=', after a flag, or as a stray argument", () => {
    const cases: [string[], RegExp, string][] = [
      [[...base, `--bogus=${FAKE_KEY}`], /^unknown argument --bogus \(its value is not shown\)/, FAKE_KEY],
      [[...base, "--bogus", FAKE_KEY], /^unknown argument --bogus\n/, FAKE_KEY],
      [[...base, `--open=${FAKE_KEY}`], /^--open takes no value \(the value is not shown\)/, FAKE_KEY],
      [[...base, `--close=${FAKE_SEED}`], /^--close takes no value/, FAKE_SEED],
      [[...base, FAKE_KEY], /^unexpected argument #7 \(not shown\)/, FAKE_KEY],
      [[FAKE_SEED, ...base], /^unexpected argument #1 \(not shown\)/, FAKE_SEED],
      [["--rpc", "http://127.0.0.1:8545", "--driver", FAKE_KEY, "--tape", "x.hex"], /^--driver takes an address/, FAKE_KEY],
      [[...base, `--from=${FAKE_KEY}`], /^--from takes an address .*not shown/, FAKE_KEY],
      [[...base, "--account", FAKE_KEY], /^--account takes a keystore name, not a key/, FAKE_KEY],
      [[...base, `--account=${FAKE_KEY.slice(2)}`], /^--account takes a keystore name, not a key/, FAKE_KEY.slice(2)],
      [[...base, `--account=${FAKE_SEED}`], /^--account takes a keystore name .*not a path \(the value is not shown\)/, FAKE_SEED],
      [[...base, "--account=../x"], /not a path \(the value is not shown\)/, "../x"],
    ];
    for (const [argv, re, value] of cases) {
      const msg = errorOf(argv);
      expect(msg).toMatch(re);
      expectUnshown(msg, value);
    }
    expect(errorOf([...base, "--rpc="])).toMatch(/^--rpc needs a value/);
    expect(errorOf([...base, "--speed"])).toMatch(/^--speed needs a value/);
  });

  it("never shows a key glued to a flag, after a lone dash, or passed as a path or URL", () => {
    const hex = FAKE_KEY.slice(2);
    const glued = [
      `--private-key${FAKE_KEY}`,
      `--pk${FAKE_KEY}`,
      `--key${FAKE_KEY}`,
      `--key:${FAKE_KEY}`,
      `--private-key:${hex}`,
      `--PK${hex}`,
    ];
    for (const arg of glued) {
      for (const argv of [[...base, arg], [arg, ...base]]) {
        const msg = errorOf(argv);
        expect(msg).toMatch(/^argument #\d+ \(not shown\) is refused/);
        expectUnshown(msg, hex);
      }
    }
    for (const arg of [`--${FAKE_KEY}`, `-${FAKE_KEY}`, `-${hex}`, `--${FAKE_SEED}`, `--bogus${hex}`]) {
      const msg = errorOf([...base, arg]);
      expect(msg).toMatch(/^unknown argument argument #7 \(not shown\)/);
      expectUnshown(msg, arg.replace(/^-+/, "").replace(/^0x/, ""));
    }
    for (const argv of [
      ["--rpc", "http://127.0.0.1:8545", "--driver", "0x69c1d8B847Cb3BE53f2EB0457e3617829ac45583", "--tape", FAKE_KEY],
      ["--rpc", "http://127.0.0.1:8545", "--driver", "0x69c1d8B847Cb3BE53f2EB0457e3617829ac45583", `--tape=${FAKE_SEED}`],
      ["--rpc", FAKE_KEY, "--driver", "0x69c1d8B847Cb3BE53f2EB0457e3617829ac45583", "--tape", "x.hex"],
    ]) {
      const msg = errorOf(argv);
      expect(msg).toMatch(/^--(tape|rpc) takes a (file path|URL); this one looks like a key or a seed phrase \(the value is not shown\)$/);
      expectUnshown(msg, argv.join(" ").includes(FAKE_SEED) ? FAKE_SEED : hex);
    }
    // The CLI's last line of defence: whatever an error carries, 64+ hex digits are replaced.
    expect(redactHex(`ENOENT: no such file or directory, open '${FAKE_KEY}'`)).toBe(
      "ENOENT: no such file or directory, open '<64+ hex digits, not shown>'",
    );
    expect(redactHex(`x ${hex} y`)).not.toContain(hex.slice(0, 6));
    // Plain names keep their exact message, and names that only start alike stay unknown arguments.
    expect(shownName("--mnemonic_passphrase", 0)).toBe("--mnemonic_passphrase");
    expect(RAW_KEY_FLAG.test("--keystore")).toBe(false);
    expect(RAW_KEY_FLAG.test("--pkey")).toBe(false);
  });

  it("parses --flag=value like --flag value", () => {
    const eq = parseArgs(
      ["--rpc=http://127.0.0.1:8545", "--driver=0x69c1d8B847Cb3BE53f2EB0457e3617829ac45583", "--tape=x.hex", "--speed=2", "--account=deployer", "--max-items=7", "--open"],
      {},
    );
    expect(eq.accountName).toBe("deployer");
    expect(eq.opts).toMatchObject({
      rpc: "http://127.0.0.1:8545",
      driver: "0x69c1d8B847Cb3BE53f2EB0457e3617829ac45583",
      tape: "x.hex",
      speed: 2,
      maxItems: 7,
      open: true,
    });
    // A URL's own '=' stays in the value.
    expect(parseArgs([...base.slice(2), "--rpc=http://h/?k=v"], {}).opts.rpc).toBe("http://h/?k=v");
  });

  it("gives the O4 commands with --account deployer and no comments", () => {
    const lines = O4_USAGE.split("\n");
    expect(lines.some((l) => l.includes("'schedule(uint64[],uint128[])'") && l.includes("chunks/probe.hex"))).toBe(true);
    expect(lines.some((l) => l.includes("'seal()'"))).toBe(true);
    expect(lines.some((l) => l.startsWith("npx tsx tape/driver.ts") && l.includes("--open --close"))).toBe(true);
    for (const l of lines) {
      expect(l).not.toContain("#");
      if (l.startsWith("cast send") || l.startsWith("npx tsx tape/driver.ts")) expect(l).toContain("--account deployer");
      expect(l).not.toMatch(/private-key|TAPE_DRIVER_PK/);
    }
    expect(USAGE).toContain(O4_USAGE);
    // The header comment of tape/driver.ts carries the same lines.
    const header = readFileSync("tape/driver.ts", "utf8").split("\n");
    for (const l of lines) expect(header).toContain(`//   ${l}`);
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

  it("opens, stops after 400 items, resumes from on-chain state signing with a keystore account, and closes with the committed hash", async () => {
    const quiet = () => {};
    const pollMs = 20;
    const first = await runDriver({ rpc, driver, tape, speed: 0, from, open: true, maxItems: 400, log: quiet, pollMs });
    expect(first.applied).toBe(400);
    expect(first.done).toBe(false);
    expect(Number(first.state.nextSeq) + Number(first.state.nextTickNo) - 1).toBe(400);

    // The operator's path (--account): a throwaway keystore, decrypted in-process, signs locally from here on.
    const dir = mkdtempSync(join(tmpdir(), "driver-anvil-keystore-"));
    let operator: LocalAccount;
    try {
      writeFileSync(join(dir, "operator"), JSON.stringify(throwawayKeystore("pw-anvil").json));
      operator = await keystoreAccount("operator", { dir, prompt: async () => "pw-anvil" });
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
    const chain = { id: 31337, name: "anvil", nativeCurrency: { name: "ETH", symbol: "ETH", decimals: 18 }, rpcUrls: { default: { http: [rpc] } } } as const;
    const pc0 = createPublicClient({ transport: http(rpc), pollingInterval: 20 });
    await createTestClient({ mode: "anvil", transport: http(rpc) }).setBalance({ address: operator.address, value: parseEther("10") });
    const OWN = parseAbi(["function transferOwnership(address)", "function acceptOwnership()", "function owner() view returns (address)"]);
    const unlocked = createWalletClient({ account: from, chain, transport: http(rpc) });
    await pc0.waitForTransactionReceipt({ hash: await unlocked.writeContract({ address: driver, abi: OWN, functionName: "transferOwnership", args: [operator.address] }) });
    const signer = createWalletClient({ account: operator, chain, transport: http(rpc) });
    await pc0.waitForTransactionReceipt({ hash: await signer.writeContract({ address: driver, abi: OWN, functionName: "acceptOwnership" }) });
    expect(await pc0.readContract({ address: driver, abi: OWN, functionName: "owner" })).toBe(operator.address);

    const second = await runDriver({ rpc, driver, tape, speed: 0, account: operator, close: true, log: quiet, pollMs });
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
