import { existsSync, readFileSync } from "node:fs";
import { keccak256, type Hex } from "viem";
import { describe, expect, it } from "vitest";

import { VERIFY_SH, compareCode, maskImmutables, parseForgeLog, pinOf } from "./team_bytecode_mini.ts";

describe("ops/team_bytecode_mini", () => {
  it("reads the forge script's MATCH / DIFFER lines and its closing line", () => {
    const log = [
      "Script ran successfully.",
      "",
      "== Logs ==",
      "  MATCH  ReactiveAllocator 0xC3E8fe5932f19904c04bcF28dE409a1b556348d1 19053",
      "  DIFFER EqualizeUtilizationsStrategy 0xD05FEFE8734eDb828E5F9cB1ea3aa874ee5C43c6 3314",
    ].join("\n");
    const p = parseForgeLog(log);
    expect(p.lines).toEqual([
      { result: "MATCH", contract: "ReactiveAllocator", address: "0xC3E8fe5932f19904c04bcF28dE409a1b556348d1", codeSize: 19053 },
      { result: "DIFFER", contract: "EqualizeUtilizationsStrategy", address: "0xD05FEFE8734eDb828E5F9cB1ea3aa874ee5C43c6", codeSize: 3314 },
    ]);
    expect(p.allMatch).toBe(false);
    expect(parseForgeLog(`${log}\n  all team contracts match the standalone build (immutables masked)`).allMatch).toBe(true);
  });

  it("takes the pin from script/verify_team_bytecode.sh", () => {
    expect(pinOf('X=1\nPIN="bf6f162f4f839d9b67341cab1589f781a7a4d93f"\n')).toBe("bf6f162f4f839d9b67341cab1589f781a7a4d93f");
    expect(() => pinOf("PIN=bf6f162")).toThrow(/no PIN/);
    expect(pinOf(readFileSync(VERIFY_SH, "utf8")).slice(0, 7)).toBe("bf6f162");
  });

  it("masks immutables on both sides before comparing, and nothing else", () => {
    const art = (object: Hex) => ({ deployedBytecode: { object, immutableReferences: { "7": [{ start: 1, length: 2 }] } } });
    expect(maskImmutables("0x11223344", { "7": [{ start: 1, length: 2 }] })).toBe("0x11000044");
    expect(maskImmutables("0x1122", { "7": [{ start: 1, length: 4 }] })).toBe("0x1100");
    const same = compareCode("0x11aabb44", art("0x11000044"));
    expect(same).toMatchObject({ match: true, codeSize: 4, codeKeccak256: keccak256("0x11aabb44"), maskedKeccak256: keccak256("0x11000044") });
    expect(compareCode("0x12aabb44", art("0x11000044")).match).toBe(false);
    expect(compareCode("0x11aabb4455", art("0x11000044")).match).toBe(false);
  });

  it("the record: 5 of 5 team contracts match the pin on both chains, by forge and by eth_getCode at a recorded block", () => {
    const p = "reports/team-bytecode-mini.json";
    if (!existsSync(p)) return;
    const r = JSON.parse(readFileSync(p, "utf8"));
    expect(r.pin).toMatchObject({ short: "bf6f162", matchesPin: true, clean: true });
    expect(r.summary).toEqual({ contracts: 5, match: 5, allMatch: true });
    expect(r.chains.map((c: { chainId: number }) => c.chainId)).toEqual([84532, 5318007]);
    for (const c of r.chains) {
      expect(c.exitStatus).toBe(0);
      expect(c.forgeAllMatch).toBe(true);
      expect(c.command).toBe(`RPC_URL=${c.rpc} DEPLOYMENT=${c.deployment} script/verify_team_bytecode.sh`);
      expect(c.forgeEnv).toEqual(["FOUNDRY_OUT=<tmp>/out", "FOUNDRY_CACHE_PATH=<tmp>/cache", "FOUNDRY_BROADCAST=<tmp>/broadcast"]);
      expect(c.headAfter).toBeGreaterThanOrEqual(c.headBefore);
      for (const x of c.contracts) {
        expect(x.match, x.key).toBe(true);
        expect(x.forge).toEqual({ result: "MATCH", codeSize: x.getCode.codeSize });
        expect(x.getCode.block).toBe(c.headAfter);
        expect(x.getCode.maskedKeccak256).toBe(x.getCode.standaloneMaskedKeccak256);
      }
    }
    const keys = r.chains.flatMap((c: { contracts: { key: string }[] }) => c.contracts.map((x) => x.key));
    expect(keys).toEqual(["allocAC", "allocB", "equalize", "rrAC", "rrB"]);
  });
});
