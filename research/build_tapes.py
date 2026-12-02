"""Build canonical Foresight tapes (tape/SCHEMA.md) from keyless public archive RPCs.

Usage:
    .venv/bin/python build_tapes.py july-train july-holdout kelpdao

Each tape lands in tape/raw/<tape>/ with manifest.json, logs.jsonl and truth.jsonl. All RPC responses are cached in
tape/raw/<tape>/rpc-cache/rpc.sqlite, so a rebuild is offline and byte-identical.

Conventions (documented in research/README.md):
- Time-specified tapes: fromBlock is the first block with timestamp > fromTime; toBlock is the last block with
  timestamp <= toTime.
- Block-specified tapes (kelpdao): fromTime = ts(fromBlock) - 1 so that the first truth row is the pre-state;
  toTime = ts(toBlock).
- Truth boundary k is T_k = fromTime + 80k for T_k <= toTime, read at the last block with timestamp <= T_k.
- Aave u = liquidityRate / (variableBorrowRate * (1 - RF)), with RF read from the reserve configuration at the same
  block (the rate-implied supply usage ratio; see README for the comparison against debt / (debt + liquidity)).
"""
from __future__ import annotations

import hashlib
import json
import os
import sys
import time

from chain import (
    AAVE_POOL,
    MARKETS,
    MORPHO,
    MORPHO_TOPICS,
    MULTICALL3,
    SEL_AAVE_RESERVE_DATA,
    SEL_ID_TO_PARAMS,
    SEL_MARKET,
    T_RDU,
    WETH,
    BlockClock,
    aave_u,
    dec_aave_reserve,
    dec_aggregate3,
    dec_market,
    enc_aggregate3,
    pad32,
    topic_addr,
    words,
)
from rpc import Rpc

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
RAW = os.path.join(ROOT, "tape", "raw")
TICK = 80

TAPES = {
    "july-train": {"fromTime": 1752451200, "toTime": 1752883200, "lo": 22_900_000, "hi": 22_960_000},  # 07-14..07-19
    "july-holdout": {"fromTime": 1752883200, "toTime": 1753488000, "lo": 22_940_000, "hi": 23_010_000},  # 07-19..07-26
    "kelpdao": {"fromBlock": 24906625, "toBlock": 24913825},  # 2026-04-18, 24 h
}
ROLE_ORDER = ["M1", "M2", "L"]


def market_meta(rpc: Rpc, mid: str) -> dict:
    w = words(rpc.call("eth_call", [{"to": MORPHO, "data": SEL_ID_TO_PARAMS + pad32(mid)}, "latest"]))
    h = lambda x: "0x" + hex(x)[2:].rjust(40, "0")  # noqa: E731
    return {"loanToken": h(w[0]), "collateralToken": h(w[1]), "oracle": h(w[2]), "irm": h(w[3]), "lltv": str(w[4])}


def norm_log(l: dict, clock: BlockClock) -> dict:
    b = int(l["blockNumber"], 16)
    ts = l.get("blockTimestamp")
    ts = int(ts, 16) if isinstance(ts, str) else (ts if ts is not None else clock.known.get(b))
    return {
        "blockNumber": b,
        "blockTimestamp": ts,
        "txHash": l["transactionHash"],
        "txIndex": int(l["transactionIndex"], 16),
        "logIndex": int(l["logIndex"], 16),
        "address": l["address"].lower(),
        "topics": [t.lower() for t in l["topics"]],
        "data": l["data"].lower(),
    }


def fetch_logs(rpc: Rpc, ids: list[str], frm: int, to: int) -> list[dict]:
    morpho = rpc.get_logs(MORPHO, [MORPHO_TOPICS, ids], frm, to, step=5000)
    aave = rpc.get_logs(AAVE_POOL, [T_RDU, topic_addr(WETH)], frm, to, step=5000)
    return morpho + aave


def truth_rows(rpc: Rpc, clock: BlockClock, ids: list[str], boundaries: list[int], lo: int, hi: int) -> list[dict]:
    blocks = clock.resolve(boundaries, lo, hi)
    calls_mc = [(MORPHO, SEL_MARKET + pad32(i)) for i in ids] + [(AAVE_POOL, SEL_AAVE_RESERVE_DATA + pad32(WETH))]
    data = enc_aggregate3(calls_mc)
    res = rpc.call_many([("eth_call", [{"to": MULTICALL3, "data": data}, hex(b)]) for b in blocks])
    rows = []
    for T, b, ret in zip(boundaries, blocks, res):
        dec = dec_aggregate3(ret)
        mk = {}
        for i, (ok, rd) in zip(ids, dec[: len(ids)]):
            m = dec_market(rd) if ok and len(rd) >= 2 + 64 * 6 else {"tsa": 0, "tss": 0, "tba": 0, "tbs": 0, "lastUpdate": 0, "fee": 0}
            mk[i] = {k: (str(v) if k != "lastUpdate" else v) for k, v in m.items()}
        ok, rd = dec[-1]
        a = dec_aave_reserve(rd)
        rows.append(
            {
                "t": T,
                "block": b,
                "markets": mk,
                "aave": {
                    "liquidityRate": str(a["liquidityRate"]),
                    "variableBorrowRate": str(a["variableBorrowRate"]),
                    "reserveFactorBps": a["reserveFactorBps"],
                    "u": aave_u(a["liquidityRate"], a["variableBorrowRate"], a["reserveFactorBps"]),
                },
            }
        )
    return rows


def write_jsonl(path: str, rows: list[dict]) -> str:
    with open(path, "w") as f:
        for r in rows:
            f.write(json.dumps(r, separators=(",", ":")) + "\n")
    return hashlib.sha256(open(path, "rb").read()).hexdigest()


def build_tape(name: str, spec: dict, ids_by_role: dict[str, str] | None = None, out_dir: str | None = None,
               rpc: Rpc | None = None, extra: dict | None = None) -> dict:
    out = out_dir or os.path.join(RAW, name)
    os.makedirs(out, exist_ok=True)
    rpc = rpc or Rpc(os.path.join(out, "rpc-cache", "rpc.sqlite"), verbose=True)
    clock = BlockClock(rpc)
    ids_by_role = ids_by_role or {r: MARKETS[r] for r in ROLE_ORDER}
    roles = list(ids_by_role)
    ids = [ids_by_role[r] for r in roles]
    t0 = time.time()
    if "fromBlock" in spec:
        frm, to = spec["fromBlock"], spec["toBlock"]
        clock.fetch_ts([frm, to])
        from_time, to_time = clock.known[frm] - 1, clock.known[to]
    else:
        from_time, to_time = spec["fromTime"], spec["toTime"]
        b0, b1 = clock.resolve([from_time, to_time], spec["lo"], spec["hi"])
        frm, to = b0 + 1, b1
    raw = fetch_logs(rpc, ids, frm, to)
    clock.add((int(l["blockNumber"], 16), int(l["blockTimestamp"], 16)) for l in raw if l.get("blockTimestamp"))
    missing_ts = sorted({int(l["blockNumber"], 16) for l in raw if not l.get("blockTimestamp")})
    clock.fetch_ts(missing_ts)
    logs = sorted((norm_log(l, clock) for l in raw), key=lambda l: (l["blockNumber"], l["logIndex"]))
    # dedup (overlapping chunk edges)
    seen, uniq = set(), []
    for l in logs:
        k = (l["blockNumber"], l["logIndex"])
        if k not in seen:
            seen.add(k)
            uniq.append(l)
    logs = uniq
    boundaries = list(range(from_time, to_time + 1, TICK))
    truth = truth_rows(rpc, clock, ids, boundaries, max(1, frm - 50), to)
    h_logs = write_jsonl(os.path.join(out, "logs.jsonl"), logs)
    h_truth = write_jsonl(os.path.join(out, "truth.jsonl"), truth)
    manifest = {
        "tape": name,
        "chainId": 1,
        "fromBlock": frm,
        "toBlock": to,
        "fromTime": from_time,
        "toTime": to_time,
        "morpho": MORPHO,
        "markets": [{"role": r, "id": ids_by_role[r], **market_meta(rpc, ids_by_role[r])} for r in roles],
        "aave": {"pool": AAVE_POOL, "asset": "WETH", "reserve": WETH},
        "tickSeconds": TICK,
        "counts": {"logs": len(logs), "truth": len(truth)},
        "sha256": {"logs": h_logs, "truth": h_truth},
        "builder": "research/build_tapes.py",
    }
    if extra:
        manifest.update(extra)
    with open(os.path.join(out, "manifest.json"), "w") as f:
        json.dump(manifest, f, indent=2)
    print(f"[{name}] blocks {frm}..{to} logs={len(logs)} ticks={len(truth)} http={rpc.n_http} hits={rpc.n_hits} "
          f"{time.time() - t0:.0f}s", flush=True)
    return manifest


if __name__ == "__main__":
    for n in sys.argv[1:] or list(TAPES):
        build_tape(n, TAPES[n])
