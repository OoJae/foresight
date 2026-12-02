"""Tape loader, exact Morpho mirror and the per-tick event stream the model consumes.

The stream mirrors what FR-LAB sees in the lab (spec §5.1-5.2): the five Morpho topics without AccrueInterest, Aave
ReserveDataUpdated for WETH, and a TapeTick every 80 s whose truth totals resync the mirror.
"""
from __future__ import annotations

import json
import os
from dataclasses import dataclass, field

from chain import T_ACCRUE, T_BORROW, T_LIQUIDATE, T_RDU, T_REPAY, T_SUPPLY, T_WITHDRAW, words

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
RAW = os.path.join(ROOT, "tape", "raw")

KIND = {T_SUPPLY: "S", T_WITHDRAW: "W", T_BORROW: "B", T_REPAY: "R", T_ACCRUE: "A", T_LIQUIDATE: "L"}


def load_jsonl(p: str) -> list[dict]:
    with open(p) as f:
        return [json.loads(x) for x in f if x.strip()]


@dataclass
class Tape:
    name: str
    manifest: dict
    logs: list[dict]
    truth: list[dict]
    ids: list[str] = field(default_factory=list)  # market ids in role order of the manifest
    roles: list[str] = field(default_factory=list)


def load_tape(name: str, base: str = RAW) -> Tape:
    d = os.path.join(base, name)
    m = json.load(open(os.path.join(d, "manifest.json")))
    t = Tape(name, m, load_jsonl(os.path.join(d, "logs.jsonl")), load_jsonl(os.path.join(d, "truth.jsonl")))
    t.ids = [x["id"].lower() for x in m["markets"]]
    t.roles = [x["role"] for x in m["markets"]]
    return t


def apply_event(st: dict, kind: str, w: list[int], ts: int | None = None) -> None:
    """Morpho.sol state transitions, from the event payload alone (exact to the wei)."""
    if kind == "S":
        st["tsa"] += w[0]
        st["tss"] += w[1]
    elif kind == "W":
        st["tsa"] -= w[1]
        st["tss"] -= w[2]
    elif kind == "B":
        st["tba"] += w[1]
        st["tbs"] += w[2]
    elif kind == "R":
        st["tba"] = max(0, st["tba"] - w[0])
        st["tbs"] -= w[1]
    elif kind == "A":
        st["tba"] += w[1]
        st["tsa"] += w[1]
        st["tss"] += w[2]
        if ts is not None:
            st["lastUpdate"] = ts
    elif kind == "L":
        st["tbs"] -= w[1]
        st["tba"] = max(0, st["tba"] - w[0])
        st["tbs"] -= w[4]
        st["tba"] -= w[3]
        st["tsa"] -= w[3]


def market_state(row: dict, mid: str) -> dict:
    m = row["markets"][mid]
    return {"tsa": int(m["tsa"]), "tss": int(m["tss"]), "tba": int(m["tba"]), "tbs": int(m["tbs"]),
            "lastUpdate": int(m["lastUpdate"])}


@dataclass
class Ev:
    """One exogenous Morpho event as the model sees it."""
    ts: int
    block: int
    log_index: int
    tx: str
    m: int  # market index
    kind: str  # S W B R L
    assets: int  # wei; for L: repaid assets
    tsa0: int  # mirror totals before the event
    tba0: int
    tsa1: int  # after
    tba1: int


@dataclass
class Tick:
    k: int  # tick number (1..K); tick k covers (T_{k-1}, T_k]
    t: int
    events: list[Ev]
    # (ts, u, block, logIndex) Aave updates inside the tick, after the lab's re-emission filter. (block, logIndex) is
    # the chain order the TapeDriver re-emits them in, so the model merges them with Morpho events by it (no look-ahead
    # to a later log of the same block or second).
    aave: list[tuple[int, float, int, int]]
    truth: list[tuple[int, int]]  # per market (tsa, tba) at T_k
    aave_truth_u: float


def aave_u_from_log(data: str, rf_bps: int) -> float:
    w = words(data)
    lr, vbr = w[0], w[2]
    return 0.0 if vbr == 0 else lr / (vbr * (1 - rf_bps / 10000))


def build_stream(tape: Tape, aave_filter: bool = True) -> tuple[list[Tick], dict]:
    """Turn a tape into ticks. The mirror resyncs to truth at every boundary (TapeTick) and applies the five
    exogenous Morpho topics in between, exactly like FR-LAB. Returns (ticks, info)."""
    ids = tape.ids
    idx = {mid: i for i, mid in enumerate(ids)}
    rf = tape.truth[0]["aave"].get("reserveFactorBps", 1500)
    st = [market_state(tape.truth[0], mid) for mid in ids]
    T = [r["t"] for r in tape.truth]
    ticks: list[Tick] = []
    li = 0
    logs = tape.logs
    # skip logs at or before T_0 (the first truth row is the pre-state)
    while li < len(logs) and logs[li]["blockTimestamp"] <= T[0]:
        li += 1
    last_aave_emit_u, last_aave_emit_t = None, -10**12
    for k in range(1, len(T)):
        evs: list[Ev] = []
        aave: list[tuple[int, float]] = []
        while li < len(logs) and logs[li]["blockTimestamp"] <= T[k]:
            l = logs[li]
            li += 1
            t0 = l["topics"][0]
            if t0 == T_RDU:
                u = aave_u_from_log(l["data"], rf)
                if not aave_filter or last_aave_emit_u is None or abs(u - last_aave_emit_u) >= 0.0025 or \
                        l["blockTimestamp"] - last_aave_emit_t >= 300:
                    aave.append((l["blockTimestamp"], u, l["blockNumber"], l["logIndex"]))
                    last_aave_emit_u, last_aave_emit_t = u, l["blockTimestamp"]
                continue
            kind = KIND.get(t0)
            mid = l["topics"][1] if len(l["topics"]) > 1 else None
            if kind is None or mid not in idx or kind == "A":
                continue  # AccrueInterest is replaced by TapeTick truth in the lab
            m = idx[mid]
            w = words(l["data"])
            s = st[m]
            a0, b0 = s["tsa"], s["tba"]
            apply_event(s, kind, w)
            assets = {"S": w[0], "W": w[1], "B": w[1], "R": w[0], "L": w[0]}[kind]
            evs.append(Ev(l["blockTimestamp"], l["blockNumber"], l["logIndex"], l["txHash"], m, kind, assets, a0, b0,
                          s["tsa"], s["tba"]))
        row = tape.truth[k]
        for m, mid in enumerate(ids):
            st[m] = market_state(row, mid)
        ticks.append(Tick(k, T[k], evs, aave, [(s["tsa"], s["tba"]) for s in st], row["aave"]["u"]))
    info = {"rf_bps": rf, "u0": [s0["tba"] / s0["tsa"] if s0["tsa"] else 0.0 for s0 in
                                 [market_state(tape.truth[0], mid) for mid in ids]],
            "aave_u0": tape.truth[0]["aave"]["u"]}
    return ticks, info


def verify_mirror(tape: Tape) -> dict:
    """Replay ALL six Morpho topics from truth[0] and compare with every truth row (exact, to the wei)."""
    ids = tape.ids
    idx = {mid: i for i, mid in enumerate(ids)}
    st = [market_state(tape.truth[0], mid) for mid in ids]
    li = 0
    logs = tape.logs
    T = [r["t"] for r in tape.truth]
    while li < len(logs) and logs[li]["blockTimestamp"] <= T[0]:
        li += 1
    mism = 0
    first = None
    for k in range(1, len(T)):
        while li < len(logs) and logs[li]["blockTimestamp"] <= T[k]:
            l = logs[li]
            li += 1
            kind = KIND.get(l["topics"][0])
            if kind is None or l["address"].lower() != tape.manifest["morpho"].lower():
                continue
            mid = l["topics"][1]
            if mid in idx:
                apply_event(st[idx[mid]], kind, words(l["data"]), l["blockTimestamp"])
        for m, mid in enumerate(ids):
            tr = market_state(tape.truth[k], mid)
            if tr != st[m]:
                mism += 1
                if first is None:
                    first = (k, mid, tr, dict(st[m]))
                st[m] = tr
    return {"rows": len(T) - 1, "markets": len(ids), "mismatches": mism, "first": first}
