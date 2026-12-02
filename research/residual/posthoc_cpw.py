"""POST HOC diagnostic, decided AFTER the out-of-sample results were seen (information only; it cannot change the
verdict or the champion).

Question: the champion H1 beats CP* (gamma 0.001) but not CPw (CP* with gamma 0.0005) on the bank. Do the learned
experts add anything on top of the better simple rule? Same H1 configuration (beta, alpha, scope, no own ACI) and the
same D0 experts, with CPw in place of CP* as the first expert. Compared against CPw and CP*.

    cd research && .venv/bin/python residual/posthoc_cpw.py     # writes research/residual/posthoc_cpw.json
"""
from __future__ import annotations

import copy
import json
import os
import pickle
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import common as C  # noqa: E402
import metrics as MT  # noqa: E402
from predictors import Spec, run_variant  # noqa: E402

E = C.E


def main():
    data = C.load(C.SETS, with_x=False)
    obj = pickle.load(open(os.path.join(C.CACHE, "champion_runs.pkl"), "rb"))
    runs = obj["runs"]
    choice = json.load(open(os.path.join(HERE, "train_choice.json")))
    spec = Spec.from_dict(choice["family_champions"]["H1"]["spec"])
    alt = copy.copy(data)
    alt.sets = {s: [copy.copy(c) for c in v] for s, v in data.sets.items()}
    for v in alt.sets.values():
        for c in v:
            c.cp = c.cpw  # the first Hedge expert becomes CPw
    r = run_variant(spec, alt, C.SETS, {"esn": runs["D0E"], "lin": runs["D0L"]})
    out = {"note": "post hoc, after the out-of-sample results; information only", "spec": spec.name + " with CPw as expert 1"}
    for s in C.SETS:
        ctxs = data.sets[s]
        q = r[s]["q"]
        out[s] = {"h1cpw/cpw": MT.ratio_ci(ctxs, q, [c.cpw for c in ctxs]),
                  "h1cpw/cp": MT.ratio_ci(ctxs, q, [c.cp for c in ctxs]),
                  "h1/cpw": MT.ratio_ci(ctxs, runs["H1"][s]["q"], [c.cpw for c in ctxs]),
                  "coverage": MT.coverage(ctxs, q)["all"]}
        if r[s].get("frz"):
            out[s]["h1cpw/frozen"] = MT.ratio_ci(ctxs, q, r[s]["frz"])
        print(s, {k: (round(v["ratio"], 3), round(v["lo"], 3), round(v["hi"], 3)) for k, v in out[s].items() if "ratio" in v},
              "cov", round(out[s]["coverage"]["cov"], 3), flush=True)
    json.dump(E.strip(out), open(os.path.join(HERE, "posthoc_cpw.json"), "w"), indent=1)


if __name__ == "__main__":
    main()
