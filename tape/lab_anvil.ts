// Test helper: deploys the replay lab's chain side (Morpho Blue, AdaptiveCurveIrm, tWETH/mwstETH/mweETH, 12
// OracleMocks, 12 clone markets in four triplets, TapeDriver) on a local node from the forge artifacts in out/lab,
// using an unlocked account (anvil). Vaults, probe and meter are not deployed: the driver works without them.
// Requires `FOUNDRY_PROFILE=lab forge build` first. Never used against a public network.

import { existsSync, readFileSync } from "node:fs";
import { join } from "node:path";
import {
  createPublicClient,
  createWalletClient,
  getContractAddress,
  http,
  keccak256,
  encodeAbiParameters,
  type Abi,
  type Address,
  type Chain,
  type Hex,
} from "viem";

export const ARTIFACTS = {
  Morpho: "out/lab/Morpho.sol/Morpho.json",
  AdaptiveCurveIrm: "out/lab/AdaptiveCurveIrm.sol/AdaptiveCurveIrm.json",
  LabToken: "out/lab/LabToken.sol/LabToken.json",
  OracleMock: "out/lab/OracleMock.sol/OracleMock.json",
  TapeDriver: "out/lab/TapeDriver.sol/TapeDriver.json",
} as const;

export function artifactsPresent(root = "."): boolean {
  return Object.values(ARTIFACTS).every((p) => existsSync(join(root, p)));
}

function artifact(name: keyof typeof ARTIFACTS, root = "."): { abi: Abi; bytecode: Hex } {
  const j = JSON.parse(readFileSync(join(root, ARTIFACTS[name]), "utf8"));
  return { abi: j.abi as Abi, bytecode: j.bytecode.object as Hex };
}

export interface MarketParams {
  loanToken: Address;
  collateralToken: Address;
  oracle: Address;
  irm: Address;
  lltv: bigint;
}

export interface Lab {
  morpho: Address;
  irm: Address;
  tWETH: Address;
  driver: Address;
  markets: MarketParams[];
}

const MP = {
  type: "tuple",
  components: [
    { name: "loanToken", type: "address" },
    { name: "collateralToken", type: "address" },
    { name: "oracle", type: "address" },
    { name: "irm", type: "address" },
    { name: "lltv", type: "uint256" },
  ],
} as const;

export const marketId = (p: MarketParams): Hex => keccak256(encodeAbiParameters([MP], [p]));

export async function deployLab(rpc: string, from: Address, root = "."): Promise<Lab> {
  const pc = createPublicClient({ transport: http(rpc), pollingInterval: 20 });
  const chainId = await pc.getChainId();
  const chain = { id: chainId, name: "local", nativeCurrency: { name: "ETH", symbol: "ETH", decimals: 18 }, rpcUrls: { default: { http: [rpc] } } } as Chain;
  const wc = createWalletClient({ account: from, chain, transport: http(rpc), pollingInterval: 20 });

  const deploy = async (name: keyof typeof ARTIFACTS, args: unknown[]): Promise<Address> => {
    const { abi, bytecode } = artifact(name, root);
    const nonce = await pc.getTransactionCount({ address: from });
    const hash = await wc.deployContract({ abi, bytecode, args: args as never, account: from, chain, gas: 15_000_000n });
    const r = await pc.waitForTransactionReceipt({ hash });
    if (r.status !== "success") throw new Error(`deploy ${name} failed`);
    return r.contractAddress ?? getContractAddress({ from, nonce: BigInt(nonce) });
  };
  const call = async (name: keyof typeof ARTIFACTS, address: Address, functionName: string, args: unknown[]) => {
    const { abi } = artifact(name, root);
    const hash = await wc.writeContract({ address, abi, functionName, args: args as never, account: from, chain, gas: 5_000_000n });
    const r = await pc.waitForTransactionReceipt({ hash });
    if (r.status !== "success") throw new Error(`${name}.${functionName} failed`);
  };

  const morpho = await deploy("Morpho", [from]);
  const irm = await deploy("AdaptiveCurveIrm", [morpho]);
  await call("Morpho", morpho, "enableIrm", [irm]);
  await call("Morpho", morpho, "enableLltv", [965_000_000_000_000_000n]);
  await call("Morpho", morpho, "enableLltv", [945_000_000_000_000_000n]);
  const tWETH = await deploy("LabToken", ["tWETH", from]);
  const mwstETH = await deploy("LabToken", ["mwstETH", from]);
  const mweETH = await deploy("LabToken", ["mweETH", from]);

  const markets: MarketParams[] = [];
  for (let j = 0; j < 4; j++) {
    for (const [collateral, lltv] of [
      [mwstETH, 965_000_000_000_000_000n],
      [mweETH, 945_000_000_000_000_000n],
      [mwstETH, 945_000_000_000_000_000n],
    ] as const) {
      const oracle = await deploy("OracleMock", [10n ** 36n]);
      const p: MarketParams = { loanToken: tWETH, collateralToken: collateral, oracle, irm, lltv };
      await call("Morpho", morpho, "createMarket", [p]);
      markets.push(p);
    }
  }
  const driver = await deploy("TapeDriver", [morpho, tWETH, irm, from]);
  for (const tok of [tWETH, mwstETH, mweETH]) {
    await call("LabToken", tok, "setAllowed", [morpho, true]);
    await call("LabToken", tok, "setAllowed", [driver, true]);
    await call("LabToken", tok, "setMinter", [driver, true]);
  }
  for (let j = 0; j < 4; j++) {
    await call("TapeDriver", driver, "setTriplet", [j, [markets[3 * j], markets[3 * j + 1], markets[3 * j + 2]]]);
  }
  return { morpho, irm, tWETH, driver, markets };
}
