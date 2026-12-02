"""Re-run the 172-config july-train grid with the CURRENT code (tune.GRIDS, predictors.run_variant) and compare every
L_train with residual/train_choice.json. Confirms the recorded choice is what the evaluated code produces, and that
only july-train is loaded. Writes verify_stats/cache/v2_tune_repro.json only.
"""
from __future__ import annotations

import json
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
RES = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, RES)

import common as C  # noqa: E402
import tune as T  # noqa: E402
from predictors import Spec, run_variant  # noqa: E402

E = C.E


def main():
    t0 = time.time()
    choice = json.load(open(os.path.join(RES, "train_choice.json")))
    data = C.load(sets=("train",))
    assert set(data.sets) == {"train"}
    ys = [c.y for c in data.sets["train"]]
    rec = {f: {r["spec"]["name"]: r["L_train"] for r in choice["grid"][f]} for f in T.FAMILIES}
    runs, maxdiff, mine = {}, 0.0, {}
    for fam in T.FAMILIES:
        ex = {"esn": runs["D0E"], "lin": runs["D0L"]} if fam == "H1" else None
        rows = []
        for s in T.GRIDS[fam]:
            r = run_variant(s, data, ("train",), ex)
            L = E.loss_sum(r["train"]["q"], ys)[0]
            maxdiff = max(maxdiff, abs(L - rec[fam][s.name]))
            rows.append({"spec": s.to_dict(), "L_train": L, "n_inputs": T.n_inputs(s)})
        best = T.pick(rows)
        mine[fam] = best["spec"]["name"]
        runs[fam] = run_variant(Spec.from_dict(best["spec"]), data, ("train",), ex)
        print(fam, len(rows), "champion", best["spec"]["name"], f"{best['L_train']:.6f}",
              "recorded", choice["family_champions"][fam]["spec"]["name"], f"[{time.time() - t0:.0f}s]", flush=True)
    out = {"max_abs_diff_L_train_vs_recorded": maxdiff,
           "champions_match": all(mine[f] == choice["family_champions"][f]["spec"]["name"] for f in T.FAMILIES),
           "mine": mine}
    print(out)
    json.dump(out, open(os.path.join(HERE, "cache", "v2_tune_repro.json"), "w"), indent=1)


if __name__ == "__main__":
    main()
