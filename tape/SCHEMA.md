# Tape raw-data schema (owned by research/; consumed by tape/ encoders, src/lab/TapeDriver and twin/)

`tape/raw/<tape>/` contains three files.

## manifest.json
```json
{
  "tape": "<name>",
  "chainId": 1,
  "fromBlock": 0,
  "toBlock": 0,
  "fromTime": 0,
  "toTime": 0,
  "morpho": "0xBBBB…",
  "markets": [{ "role": "M1|M2|L", "id": "0x…", "lltv": "…", "loanToken": "…", "collateralToken": "…" }],
  "aave": { "pool": "0x87870Bca3F3fD6335C3F4ce8392D69350B4fA4E2", "asset": "WETH", "reserve": "0xC02a…" },
  "tickSeconds": 80,
  "sha256": { "logs": "…", "truth": "…" }
}
```

## logs.jsonl
One mainnet log per line, in chain order (blockNumber, then logIndex):
```json
{
  "blockNumber": 0,
  "blockTimestamp": 0,
  "txHash": "0x…",
  "txIndex": 0,
  "logIndex": 0,
  "address": "0x…",
  "topics": ["0x…"],
  "data": "0x…"
}
```

The file includes:
- Morpho Supply, Withdraw, Borrow, Repay, AccrueInterest and Liquidate for the manifest's market ids;
- Aave Pool ReserveDataUpdated for WETH.

## truth.jsonl
One line per tick boundary, every `tickSeconds` of chain time starting at `fromTime`. The values are archive `eth_call`s at the last block whose timestamp is ≤ the boundary:
```json
{
  "t": 0,
  "block": 0,
  "markets": { "0xid": { "tsa": "…", "tss": "…", "tba": "…", "tbs": "…", "lastUpdate": 0, "fee": "…" } },
  "aave": { "liquidityRate": "…", "variableBorrowRate": "…", "u": 0.0 }
}
```

Amounts are decimal strings in wei. The Aave `u` value may be computed from on-chain totals; document the method in `research/README.md`.
