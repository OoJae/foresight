"""bank-v0: the spec §7.3 episode miner, and one tape per mined episode.

Rule (spec §7.3):
- Scope: every Ethereum Morpho market with a WETH loan and >= 1,000 WETH supplied, plus Aave v3 Core WETH,
  2024-01-01 .. 2026-11-30 (UTC, inclusive).
- Episode: the first time u >= 0.99 after at least 3 h continuously below 0.95. Window: onset - 6 h .. onset + 2 h.
- Exclusions: the KelpDAO day (onsets in 2026-04-18 00:00 .. 2026-04-20 00:00 UTC) and the training window
  (windows overlapping 2025-07-14 00:00 .. 2025-07-19 00:00 UTC).

Implementation notes (also in research/README.md):
- Universe: all CreateMarket logs with loanToken = WETH and non-zero collateral; kept if a weekly archive sample of
  market(id) ever showed totalSupplyAssets >= 1,000 WETH. The >= 1,000 WETH condition is then applied per episode
  to the supply at the window start.
- Morpho u is reconstructed per event from genesis with the exact mirror (all six topics). The mirror is checked
  against every weekly archive sample.
- Aave WETH u is the rate-implied supply usage ratio. Candidate periods are found from 2-hourly archive samples
  (u >= 0.97); ReserveDataUpdated logs are then fetched around them and the rule is applied per update.
- Bank tapes: the episode market plus the two largest other universe markets at the window start (by supply), plus
  Aave. truth.jsonl rows are produced by the exact mirror (6 topics) and the latest Aave update at each boundary,
  and every 120th row (plus the last) is checked against an archive eth_call; mismatches are reported in
  the manifest. This replaces a full eth_call per boundary to stay polite to keyless endpoints.
- A bank truth row's "block" is the last block with timestamp <= T that carries a tracked log (Morpho, any of the
  32 universe markets, or Aave WETH), not necessarily the last block with timestamp <= T. The tracked state is
  identical at both, because no tracked log lies in between. fromBlock/toBlock follow the same rule.

Usage: .venv/bin/python mine_bank.py [--episodes-only]
"""
from __future__ import annotations

import hashlib
import json
import os
import sys
import time
from collections import defaultdict

from chain import (
    AAVE_POOL,
    MORPHO,
    MORPHO_DEPLOY_BLOCK,
    MORPHO_TOPICS,
    MULTICALL3,
    SEL_AAVE_RESERVE_DATA,
    SEL_MARKET,
    T_CREATE_MARKET,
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
from tape import KIND, apply_event

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
OUT = os.path.join(ROOT, "tape", "raw", "bank-v0")
TICK = 80
START_TIME = 1704067200  # 2024-01-01 00:00 UTC
END_TIME = 1796083200  # 2026-12-01 00:00 UTC (end of 2026-11-30)
KELP_EXCL = (1776470400, 1776643200)  # 2026-04-18 00:00 .. 2026-04-20 00:00
TRAIN_EXCL = (1752451200, 1752883200)  # 2025-07-14 00:00 .. 2025-07-19 00:00
HOLDOUT = (1752883200, 1753488000)
PRE, POST = 6 * 3600, 2 * 3600
CALM_S, CALM_U, ONSET_U = 3 * 3600, 0.95, 0.99
MIN_SUPPLY = 1000 * 10**18
WEI = 10**18


def log(*a):
    print(*a, flush=True)


def onsets(series: list[tuple[int, float]], start: int, end: int) -> list[int]:
    """series: (ts, u) after each change, sorted. Returns onset times per the §7.3 rule.

    u is piecewise constant between changes. A calm spell is a maximal interval with u < CALM_U; the market is armed
    once a calm spell has lasted CALM_S; the onset is the first change with u >= ONSET_U while armed. Re-arming needs
    a new calm spell of CALM_S.
    """
    out = []
    calm_since = None
    armed = False
    for ts, u in series:
        if u < CALM_U:
            if calm_since is None:
                calm_since = ts
        else:
            if calm_since is not None and ts - calm_since >= CALM_S:
                armed = True
            calm_since = None
            if u >= ONSET_U and armed:
                if start <= ts < end:
                    out.append(ts)
                armed = False
    return out


def universe(rpc: Rpc) -> dict:
    p = os.path.join(OUT, "universe.json")
    if os.path.exists(p):
        return json.load(open(p))
    head = int(rpc.call("eth_blockNumber", []), 16)
    cm = rpc.get_logs(MORPHO, [T_CREATE_MARKET], MORPHO_DEPLOY_BLOCK, head, step=2_000_000)
    weth = []
    for l in cm:
        w = words(l["data"])
        if w[0] == int(WETH, 16) and w[1] != 0:
            weth.append({"id": l["topics"][1].lower(), "collateral": "0x" + hex(w[1])[2:].rjust(40, "0"),
                         "lltv": str(w[4]), "createdBlock": int(l["blockNumber"], 16)})
    ids = [m["id"] for m in weth]
    blocks = list(range(18_908_895, head - 100, 50_400)) + [head - 100]
    data = enc_aggregate3([(MORPHO, SEL_MARKET + pad32(i)) for i in ids])
    res = rpc.call_many([("eth_call", [{"to": MULTICALL3, "data": data}, hex(b)]) for b in blocks])
    weekly = {i: [] for i in ids}
    for b, ret in zip(blocks, res):
        for i, (ok, rd) in zip(ids, dec_aggregate3(ret)):
            if ok and len(rd) >= 2 + 64 * 6:
                m = dec_market(rd)
                weekly[i].append([b, str(m["tsa"]), str(m["tba"])])
    for m in weth:
        m["maxWeeklySupplyWeth"] = max([int(x[1]) for x in weekly[m["id"]]] + [0]) / WEI
    keep = [m for m in weth if m["maxWeeklySupplyWeth"] >= 1000]
    u = {"rule": "WETH loan, collateral != 0, max weekly totalSupplyAssets >= 1000 WETH", "nWethMarkets": len(weth),
         "markets": sorted(keep, key=lambda m: -m["maxWeeklySupplyWeth"]), "weeklyBlocks": blocks,
         "weekly": {m["id"]: weekly[m["id"]] for m in keep}}
    os.makedirs(OUT, exist_ok=True)
    json.dump(u, open(p, "w"), indent=1)
    return u


def morpho_series(rpc: Rpc, uni: dict, to_block: int) -> tuple[dict, dict, dict]:
    """Per-market event list from genesis and per-event (ts, u); mirror checked against the weekly samples."""
    ids = [m["id"] for m in uni["markets"]]
    raw = rpc.get_logs(MORPHO, [MORPHO_TOPICS, ids], MORPHO_DEPLOY_BLOCK, to_block, step=200_000)
    raw.sort(key=lambda l: (int(l["blockNumber"], 16), int(l["logIndex"], 16)))
    seen = set()
    ev = defaultdict(list)
    for l in raw:
        k = (l["blockNumber"], l["logIndex"])
        if k in seen:
            continue
        seen.add(k)
        ev[l["topics"][1].lower()].append(l)
    series, states_at = {}, {}
    weekly_check = {"compared": 0, "mismatch": 0}
    for mid in ids:
        st = {"tsa": 0, "tss": 0, "tba": 0, "tbs": 0, "lastUpdate": 0}
        ser = []
        wk = uni["weekly"][mid]
        wi = 0
        for l in ev[mid]:
            b = int(l["blockNumber"], 16)
            while wi < len(wk) and wk[wi][0] < b:
                weekly_check["compared"] += 1
                if int(wk[wi][1]) != st["tsa"] or int(wk[wi][2]) != st["tba"]:
                    weekly_check["mismatch"] += 1
                wi += 1
            ts = int(l["blockTimestamp"], 16)
            apply_event(st, KIND[l["topics"][0]], words(l["data"]), ts)
            u = st["tba"] / st["tsa"] if st["tsa"] > 0 else 0.0
            ser.append((ts, u, st["tsa"], b))
        series[mid] = ser
    return series, ev, weekly_check


def aave_series(rpc: Rpc, clock: BlockClock, b_lo: int, b_hi: int) -> tuple[list, dict]:
    """Hourly archive samples, then exact RDU logs around candidate periods (u >= 0.97)."""
    blocks = list(range(b_lo, b_hi, 600))  # ~2 h
    res = rpc.call_many([("eth_call", [{"to": AAVE_POOL, "data": SEL_AAVE_RESERVE_DATA + pad32(WETH)}, hex(b)])
                         for b in blocks])
    hourly = []
    for b, r in zip(blocks, res):
        a = dec_aave_reserve(r)
        hourly.append((b, aave_u(a["liquidityRate"], a["variableBorrowRate"], a["reserveFactorBps"]), a["reserveFactorBps"]))
    cand = [b for b, u, _ in hourly if u >= 0.97]
    # merge candidate blocks into ranges padded by one day
    ranges = []
    for b in cand:
        lo, hi = b - 7200, b + 7200
        if ranges and lo <= ranges[-1][1]:
            ranges[-1][1] = max(ranges[-1][1], hi)
        else:
            ranges.append([lo, hi])
    ser = []
    for lo, hi in ranges:
        logs = rpc.get_logs(AAVE_POOL, [T_RDU, topic_addr(WETH)], lo, hi, step=20_000)
        rf = next((r for b, _, r in hourly if b >= lo), hourly[-1][2])
        seg = []
        for l in sorted(logs, key=lambda l: (int(l["blockNumber"], 16), int(l["logIndex"], 16))):
            w = words(l["data"])
            seg.append((int(l["blockTimestamp"], 16), aave_u(w[0], w[2], rf), 0, int(l["blockNumber"], 16)))
        ser.append(seg)
    info = {"hourlySamples": len(hourly), "maxHourlyU": max(u for _, u, _ in hourly),
            "candidateRanges": ranges, "hourlyAbove097": len(cand)}
    return ser, info


def mine(rpc: Rpc) -> dict:
    uni = universe(rpc)
    log(f"universe: {len(uni['markets'])} markets (of {uni['nWethMarkets']} WETH-loan markets)")
    clock = BlockClock(rpc)
    head = int(rpc.call_many([("eth_blockNumber", [])])[0], 16) if False else 26_540_000  # pinned upper bound (2026-12-02)
    b_start, b_end = clock.resolve([START_TIME, END_TIME], 18_850_000, head)
    log(f"blocks {b_start}..{b_end}")
    series, ev, wcheck = morpho_series(rpc, uni, b_end)
    log(f"morpho logs: {sum(len(v) for v in ev.values())}; weekly mirror check {wcheck}")
    eps = []
    for m in uni["markets"]:
        ser = series[m["id"]]
        for t0 in onsets([(ts, u) for ts, u, _, _ in ser], START_TIME, END_TIME):
            # supply at window start
            tsa_ws = 0
            for ts, u, tsa, b in ser:
                if ts > t0 - PRE:
                    break
                tsa_ws = tsa
            eps.append({"kind": "morpho", "market": m["id"], "onset": t0, "supplyAtWindowStartWeth": tsa_ws / WEI})
    aser, ainfo = aave_series(rpc, clock, b_start, b_end)
    log(f"aave: {ainfo['hourlySamples']} hourly samples, max u {ainfo['maxHourlyU']:.4f}, {len(ainfo['candidateRanges'])} candidate ranges")
    for seg in aser:
        for t0 in onsets([(ts, u) for ts, u, _, _ in seg], START_TIME, END_TIME):
            eps.append({"kind": "aave", "market": "aave-weth", "onset": t0, "supplyAtWindowStartWeth": None})
    stats = {"raw": len(eps)}
    keep = []
    for e in eps:
        t0 = e["onset"]
        ws, we = t0 - PRE, t0 + POST
        reason = None
        if e["kind"] == "morpho" and e["supplyAtWindowStartWeth"] < 1000:
            reason = "supply<1k"
        elif KELP_EXCL[0] <= t0 < KELP_EXCL[1] or (ws < KELP_EXCL[1] and we > KELP_EXCL[0]):
            reason = "kelpdao-day"
        elif ws < TRAIN_EXCL[1] and we > TRAIN_EXCL[0]:
            reason = "training-window"
        e["excluded"] = reason
        e["inHoldoutWeek"] = bool(ws < HOLDOUT[1] and we > HOLDOUT[0])
        if reason is None:
            keep.append(e)
        stats[reason or "kept"] = stats.get(reason or "kept", 0) + 1
    keep.sort(key=lambda e: e["onset"])
    for n, e in enumerate(keep):
        e["episode"] = f"ep{n:03d}"
    res = {"rule": __doc__.split("Implementation notes")[0].strip(), "blocks": [b_start, b_end], "universe": len(uni["markets"]),
           "weeklyMirrorCheck": wcheck, "aave": ainfo, "stats": stats, "episodes": keep, "all": eps}
    json.dump(res, open(os.path.join(OUT, "episodes.json"), "w"), indent=1)
    log(f"episodes: {stats}")
    return res


# ---------------------------------------------------------------------------------------------------------------------
# Episode tapes
# ---------------------------------------------------------------------------------------------------------------------

LOG_POOL = [("https://rpc.mevblocker.io", 6, 0.6), ("https://ethereum.rpc.thirdweb.com", 4, 0.8),
            ("https://mainnet.gateway.tenderly.co", 2, 1.0)]
SPOT_EVERY = 120  # truth rows spot-checked against archive eth_call (every 160 min, plus the last row)


def build_episode_tapes(rpc: Rpc, uni: dict, series: dict, ev: dict, episodes: list[dict]) -> list[dict]:
    """Batch builder for all episode tapes (network calls are pooled across episodes).

    1. Markets per episode: the episode market + the two largest other universe markets by supply at the window
       start (Aave episodes: the three largest).
    2. Aave ReserveDataUpdated logs per window, fetched in <= 1000-block chunks over the log-capable endpoints.
    3. Boundary blocks from log anchors (BlockClock), probing only intervals with a missed slot.
    4. Exact mirror state at the window start (incremental over episodes sorted by time), then truth rows.
    5. Archive spot-checks (Multicall3: market(id) x3 + getReserveData) every SPOT_EVERY rows, plus RF reads.
    """
    meta = {m["id"]: m for m in uni["markets"]}
    ids_all = [m["id"] for m in uni["markets"]]
    # parsed per-market event arrays
    parsed = {}
    for mid in ids_all:
        rows = []
        for l in ev[mid]:
            rows.append((int(l["blockNumber"], 16), int(l["blockTimestamp"], 16), int(l["logIndex"], 16), KIND[l["topics"][0]],
                         words(l["data"]), l))
        parsed[mid] = rows
    ts_arr = {mid: [r[1] for r in parsed[mid]] for mid in ids_all}
    import bisect as _b

    def supply_at(mid, t):
        i = _b.bisect_right(ts_arr[mid], t) - 1
        return series[mid][i][2] if i >= 0 else 0

    plans = []
    for e in episodes:
        t0 = e["onset"]
        ft, tt = t0 - PRE, t0 + POST
        sup = sorted(((supply_at(mid, ft), mid) for mid in ids_all), reverse=True)
        chosen = [e["market"]] if e["kind"] == "morpho" else []
        for tsa, mid in sup:
            if len(chosen) >= 3:
                break
            if mid not in chosen and tsa > 0:
                chosen.append(mid)
        roles = (["E", "P1", "P2"] if e["kind"] == "morpho" else ["P0", "P1", "P2"])[: len(chosen)]
        # block bracket from any market's events around the window
        near = []
        for mid in ids_all:
            i = _b.bisect_left(ts_arr[mid], ft - 3 * 3600)
            j = _b.bisect_right(ts_arr[mid], tt + 3 * 3600)
            near += [parsed[mid][k][0] for k in range(i, j)]
        lo = (min(near) if near else 18_900_000) - 600
        hi = min(26_540_000, (max(near) if near else 26_530_000) + 600)
        plans.append({"e": e, "ft": ft, "tt": tt, "chosen": chosen, "roles": roles, "lo": lo, "hi": hi})
    log(f"planned {len(plans)} episode tapes")
    # 2. Aave logs: merge the windows (gap < 5,000 blocks) into ranges and read each range from tenderly, which takes
    #    wide eth_getLogs ranges (other keyless endpoints cap ranges at 10-1,000 blocks or time out on batches).
    wins = sorted((p["lo"], p["hi"]) for p in plans)
    merged: list[list[int]] = []
    for a, b in wins:
        if merged and a <= merged[-1][1] + 5000:
            merged[-1][1] = max(merged[-1][1], b)
        else:
            merged.append([a, b])
    alogs_all = []
    for i, (a, b) in enumerate(merged):
        alogs_all += rpc.get_logs(AAVE_POOL, [T_RDU, topic_addr(WETH)], a, b, step=50_000)
        if i % 25 == 0:
            log(f"  aave ranges {i + 1}/{len(merged)}")
    alogs_all.sort(key=lambda l: (int(l["blockNumber"], 16), int(l["logIndex"], 16)))
    ablocks = [int(l["blockNumber"], 16) for l in alogs_all]
    for p in plans:
        i = _b.bisect_left(ablocks, p["lo"])
        j = _b.bisect_right(ablocks, p["hi"])
        p["alogs"] = alogs_all[i:j]
    log(f"aave logs fetched: {len(alogs_all)} logs in {len(merged)} ranges")
    # 3. boundary blocks. Every block that carries a tracked log (all six Morpho topics of all 32 universe markets,
    #    and Aave WETH ReserveDataUpdated) is an anchor with a known timestamp. For a boundary T the truth row uses
    #    the last anchor with timestamp <= T. No tracked log lies between that anchor and the true last block <= T,
    #    so the tracked state (and an eth_call of it) is identical at both; this avoids ~20k timestamp probes.
    anchors = sorted({(int(l["blockNumber"], 16), int(l["blockTimestamp"], 16)) for l in alogs_all} |
                     {(r[0], r[1]) for mid in ids_all for r in parsed[mid]})
    a_b = [a for a, _ in anchors]
    a_t = [t for _, t in anchors]

    def floor_block(T):
        i = _b.bisect_right(a_t, T) - 1
        return a_b[i]

    for p in plans:
        b_from, b_to = floor_block(p["ft"]), floor_block(p["tt"])
        p["frm"], p["to"], p["b_from"] = b_from + 1, b_to, b_from
        p["bounds"] = list(range(p["ft"], p["tt"] + 1, TICK))
        p["bblocks"] = [floor_block(t) for t in p["bounds"]]
    log(f"boundaries resolved from {len(anchors)} log anchors")
    # 4. mirror states (incremental, episodes in time order)
    state = {mid: {"tsa": 0, "tss": 0, "tba": 0, "tbs": 0, "lastUpdate": 0} for mid in ids_all}
    ptr = {mid: 0 for mid in ids_all}
    order = sorted(range(len(plans)), key=lambda i: plans[i]["b_from"])
    for pi in order:
        p = plans[pi]
        for mid in p["chosen"]:
            rows = parsed[mid]
            while ptr[mid] < len(rows) and rows[ptr[mid]][0] <= p["b_from"]:
                r = rows[ptr[mid]]
                apply_event(state[mid], r[3], r[4], r[1])
                ptr[mid] += 1
        p["st0"] = {mid: dict(state[mid]) for mid in p["chosen"]}
    # catch-up note: markets not chosen for an episode advance lazily the next time they are chosen (exact, since
    # the pointer only moves forward and episodes are processed in block order)
    # 5. RF reads + spot checks
    calls, owner = [], []
    for pi, p in enumerate(plans):
        calls.append(("eth_call", [{"to": AAVE_POOL, "data": SEL_AAVE_RESERVE_DATA + pad32(WETH)}, hex(p["b_from"])]))
        owner.append((pi, "rf", None))
        n = len(p["bounds"])
        p["chk"] = sorted(set(list(range(0, n, SPOT_EVERY)) + [n - 1]))
        data = enc_aggregate3([(MORPHO, SEL_MARKET + pad32(i)) for i in p["chosen"]] + [(AAVE_POOL, SEL_AAVE_RESERVE_DATA + pad32(WETH))])
        for i in p["chk"]:
            calls.append(("eth_call", [{"to": MULTICALL3, "data": data}, hex(p["bblocks"][i])]))
            owner.append((pi, "chk", i))
    res = rpc.call_many(calls)
    for (pi, kind, i), r in zip(owner, res):
        p = plans[pi]
        if kind == "rf":
            p["rd0"] = dec_aave_reserve(r)
        else:
            p.setdefault("chkres", {})[i] = r
    log("spot checks fetched")
    mans = []
    for p in plans:
        try:
            mans.append(_write_episode(p, parsed, meta))
        except Exception as ex:  # noqa: BLE001
            log(f"  {p['e']['episode']} FAILED: {ex!r}")
    return mans


def _write_episode(p: dict, parsed: dict, meta: dict) -> dict:
    e = p["e"]
    d = os.path.join(OUT, e["episode"])
    os.makedirs(d, exist_ok=True)
    chosen, frm, to = p["chosen"], p["frm"], p["to"]
    mlogs = [r[5] for mid in chosen for r in parsed[mid] if frm <= r[0] <= to]
    alogs = [l for l in p["alogs"] if frm <= int(l["blockNumber"], 16) <= to]
    allogs = sorted(mlogs + alogs, key=lambda l: (int(l["blockNumber"], 16), int(l["logIndex"], 16)))
    seen, uniq = set(), []
    for l in allogs:
        k = (l["blockNumber"], l["logIndex"])
        if k not in seen:
            seen.add(k)
            uniq.append(l)
    allogs = uniq
    rows_logs = [{"blockNumber": int(l["blockNumber"], 16), "blockTimestamp": int(l["blockTimestamp"], 16),
                  "txHash": l["transactionHash"], "txIndex": int(l["transactionIndex"], 16), "logIndex": int(l["logIndex"], 16),
                  "address": l["address"].lower(), "topics": [t.lower() for t in l["topics"]], "data": l["data"].lower()}
                 for l in allogs]
    st = {mid: dict(v) for mid, v in p["st0"].items()}
    rd0 = p["rd0"]
    rf = rd0["reserveFactorBps"]
    lr, vbr = rd0["liquidityRate"], rd0["variableBorrowRate"]
    truth = []
    li = 0
    for T, B in zip(p["bounds"], p["bblocks"]):
        while li < len(allogs) and int(allogs[li]["blockNumber"], 16) <= B:
            l = allogs[li]
            li += 1
            if l["topics"][0] == T_RDU:
                w = words(l["data"])
                lr, vbr = w[0], w[2]
            else:
                apply_event(st[l["topics"][1].lower()], KIND[l["topics"][0]], words(l["data"]), int(l["blockTimestamp"], 16))
        truth.append({"t": T, "block": B,
                      "markets": {mid: {"tsa": str(st[mid]["tsa"]), "tss": str(st[mid]["tss"]), "tba": str(st[mid]["tba"]),
                                        "tbs": str(st[mid]["tbs"]), "lastUpdate": st[mid]["lastUpdate"], "fee": "0"}
                                  for mid in chosen},
                      "aave": {"liquidityRate": str(lr), "variableBorrowRate": str(vbr), "reserveFactorBps": rf,
                               "u": aave_u(lr, vbr, rf)}})
    mism = 0
    fees = {}
    for i, ret in p["chkres"].items():
        dec = dec_aggregate3(ret)
        for mid, (ok, rd) in zip(chosen, dec):
            m = dec_market(rd)
            tr = truth[i]["markets"][mid]
            fees[mid] = str(m["fee"])
            if (str(m["tsa"]), str(m["tss"]), str(m["tba"]), str(m["tbs"]), m["lastUpdate"]) != (
                    tr["tsa"], tr["tss"], tr["tba"], tr["tbs"], tr["lastUpdate"]):
                mism += 1
        a = dec_aave_reserve(dec[-1][1])
        if (str(a["liquidityRate"]), str(a["variableBorrowRate"])) != (truth[i]["aave"]["liquidityRate"], truth[i]["aave"]["variableBorrowRate"]):
            mism += 1
    for row in truth:
        for mid in chosen:
            row["markets"][mid]["fee"] = fees.get(mid, "0")
    h_logs = _write_jsonl(os.path.join(d, "logs.jsonl"), rows_logs)
    h_truth = _write_jsonl(os.path.join(d, "truth.jsonl"), truth)
    man = {"tape": f"bank-v0/{e['episode']}", "chainId": 1, "fromBlock": frm, "toBlock": to, "fromTime": p["ft"],
           "toTime": p["tt"], "morpho": MORPHO,
           "markets": [{"role": r, "id": mid, "lltv": meta[mid]["lltv"], "loanToken": WETH.lower(),
                        "collateralToken": meta[mid]["collateral"]} for r, mid in zip(p["roles"], chosen)],
           "aave": {"pool": AAVE_POOL, "asset": "WETH", "reserve": WETH}, "tickSeconds": TICK,
           "episode": e, "truthSource": "exact mirror from genesis + latest Aave update; archive spot-check every "
                                        f"{SPOT_EVERY} rows (fee from the archive read)",
           "truthSpotCheck": {"rows": len(p["chkres"]), "mismatches": mism},
           "counts": {"logs": len(rows_logs), "truth": len(truth)}, "sha256": {"logs": h_logs, "truth": h_truth},
           "builder": "research/mine_bank.py"}
    json.dump(man, open(os.path.join(d, "manifest.json"), "w"), indent=2)
    return man


def _write_jsonl(path: str, rows: list[dict]) -> str:
    with open(path, "w") as f:
        for r in rows:
            f.write(json.dumps(r, separators=(",", ":")) + "\n")
    return hashlib.sha256(open(path, "rb").read()).hexdigest()


def main():
    rpc = Rpc(os.path.join(OUT, "rpc-cache", "rpc.sqlite"), verbose=True)
    t = time.time()
    ep_path = os.path.join(OUT, "episodes.json")
    res = json.load(open(ep_path)) if os.path.exists(ep_path) and "--remine" not in sys.argv else mine(rpc)
    uni = json.load(open(os.path.join(OUT, "universe.json")))
    series, ev, _ = morpho_series(rpc, uni, res["blocks"][1])
    log(f"series ready ({time.time() - t:.0f}s)")
    mans = build_episode_tapes(rpc, uni, series, ev, res["episodes"])
    bad = [m for m in mans if m["truthSpotCheck"]["mismatches"]]
    index = {"tape": "bank-v0", "rule": res["rule"], "episodes": [
        {"episode": m["episode"]["episode"], "kind": m["episode"]["kind"], "market": m["episode"]["market"],
         "onset": m["episode"]["onset"], "inHoldoutWeek": m["episode"]["inHoldoutWeek"], "sha256": m["sha256"],
         "truthSpotCheck": m["truthSpotCheck"]} for m in mans], "stats": res["stats"],
        "weeklyMirrorCheck": res["weeklyMirrorCheck"], "spotCheckRowsWithMismatch": len(bad), "tickSeconds": TICK,
        "builder": "research/mine_bank.py"}
    json.dump(index, open(os.path.join(OUT, "manifest.json"), "w"), indent=2)
    log(f"bank-v0: {len(mans)} episode tapes, {len(bad)} with spot-check mismatches, {time.time() - t:.0f}s, http={rpc.n_http}")


if __name__ == "__main__":
    main()
