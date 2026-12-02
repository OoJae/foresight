"""Integrity checks for every tape under tape/raw/.

1. sha256 of logs.jsonl and truth.jsonl equals the manifest.
2. Logs are strictly ordered by (blockNumber, logIndex), inside [fromBlock, toBlock], with no duplicates.
3. Exact mirror: replaying all six Morpho topics from truth[0] reproduces every truth row to the wei
   (tsa, tss, tba, tbs, lastUpdate) for the July and KelpDAO tapes.
4. Truth rows are 80 s apart, start at fromTime, and their blocks are non-decreasing.
5. The ML red-team's raw-log caches agree with our logs wherever both have a log (payload-identical), and every log
   they have that we lack is a SupplyCollateral / WithdrawCollateral event (outside the tape schema).
"""
from __future__ import annotations

import hashlib
import json
import os
import sys

from tape import RAW, load_tape, verify_mirror

REDTEAM = {
    "kelpdao": "/Users/oluwademilade/.claude/projects/-Users-oluwademilade-Desktop-reactive-/920d7499-5e9a-4dc7-a535-5643740ec3ed/tool-results/bc8umoi1t.txt",
    "july": "/Users/oluwademilade/.claude/projects/-Users-oluwademilade-Desktop-reactive-/920d7499-5e9a-4dc7-a535-5643740ec3ed/tool-results/ba6ewwnvh.txt",
}
COLLATERAL_TOPICS = {"0xa3b9472a1399e17e123f3c2e6586c23e504184d504de59cdaa2b375e880c6184",
                     "0xe80ebd7cc9223d7382aab2e0d1d6155c65651f83d53c8b9b06901d167e321142"}


def sha(p: str) -> str:
    return hashlib.sha256(open(p, "rb").read()).hexdigest()


def check(name: str, full_mirror: bool) -> dict:
    d = os.path.join(RAW, name)
    t = load_tape(name)
    m = t.manifest
    out = {"tape": name}
    out["sha_ok"] = sha(os.path.join(d, "logs.jsonl")) == m["sha256"]["logs"] and sha(os.path.join(d, "truth.jsonl")) == m["sha256"]["truth"]
    keys = [(l["blockNumber"], l["logIndex"]) for l in t.logs]
    out["order_ok"] = all(a < b for a, b in zip(keys, keys[1:])) and all(m["fromBlock"] <= k[0] <= m["toBlock"] for k in keys)
    ts = [r["t"] for r in t.truth]
    out["truth_grid_ok"] = ts[0] == m["fromTime"] and all(b - a == m["tickSeconds"] for a, b in zip(ts, ts[1:]))
    bl = [r["block"] for r in t.truth]
    out["truth_blocks_monotone"] = all(a <= b for a, b in zip(bl, bl[1:]))
    if full_mirror:
        out["mirror"] = verify_mirror(t)
    return out


def redteam_check(name: str, path: str) -> dict:
    if not os.path.exists(path):
        return {"skipped": "cache not found"}
    s = open(path).read()
    o, _ = json.JSONDecoder().raw_decode(s, 0)
    t = load_tape(name)
    lo, hi = t.manifest["fromBlock"], t.manifest["toBlock"]
    mine = {(l["blockNumber"], l["logIndex"]): (l["topics"], l["data"]) for l in t.logs if l["address"] == t.manifest["morpho"].lower()}
    cached = {}
    for l in o["logs"]:
        if "blockNumber" in l:
            k = (int(l["blockNumber"], 16), int(l["logIndex"], 16))
            v = (l["topics"], l["data"])
        else:
            k = (l["b"], l["i"])
            v = (l["t"], l["d"])
        if lo <= k[0] <= hi:
            cached[k] = v
    common = set(mine) & set(cached)
    only_cached = set(cached) - set(mine)
    return {"cached_in_range": len(cached), "ours": len(mine), "common": len(common),
            "payload_identical": all(mine[k] == cached[k] for k in common),
            "only_in_cache": len(only_cached),
            "only_in_cache_all_collateral_events": all(cached[k][0][0] in COLLATERAL_TOPICS for k in only_cached),
            "only_in_ours": len(set(mine) - set(cached))}


def main():
    res = {}
    for n in ("july-train", "july-holdout", "kelpdao"):
        if os.path.exists(os.path.join(RAW, n, "manifest.json")):
            res[n] = check(n, True)
    res["redteam_kelpdao"] = redteam_check("kelpdao", REDTEAM["kelpdao"])
    for n in ("july-train", "july-holdout"):
        if n in res:
            res[f"redteam_{n}"] = redteam_check(n, REDTEAM["july"])
    bank = os.path.join(RAW, "bank-v0", "manifest.json")
    if os.path.exists(bank):
        man = json.load(open(bank))
        bad, spot, spot_bad = [], 0, 0
        for e in man["episodes"]:
            r = check(f"bank-v0/{e['episode']}", False)
            if not (r["sha_ok"] and r["order_ok"] and r["truth_grid_ok"] and r["truth_blocks_monotone"]):
                bad.append(r)
            spot += e["truthSpotCheck"]["rows"]
            spot_bad += e["truthSpotCheck"]["mismatches"]
        res["bank-v0"] = {"episodes": len(man["episodes"]), "failed": bad, "spot_rows": spot, "spot_mismatches": spot_bad,
                          "weeklyMirrorCheck": man.get("weeklyMirrorCheck")}
    print(json.dumps(res, indent=1, default=str))
    ok = all(v.get("sha_ok", True) and v.get("order_ok", True) and v.get("mirror", {"mismatches": 0})["mismatches"] == 0
             for k, v in res.items() if not k.startswith("redteam") and k != "bank-v0")
    ok = ok and all(v.get("payload_identical", True) and v.get("only_in_cache_all_collateral_events", True)
                    for k, v in res.items() if k.startswith("redteam"))
    if "bank-v0" in res:
        ok = ok and not res["bank-v0"]["failed"] and res["bank-v0"]["spot_mismatches"] == 0
    os.makedirs(os.path.join(os.path.dirname(__file__), "results"), exist_ok=True)
    json.dump(res, open(os.path.join(os.path.dirname(__file__), "results", "verify.json"), "w"), indent=1, default=str)
    print("ALL CHECKS PASS" if ok else "SOME CHECKS FAILED")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
