"""S0.1b tuning on july-train ONLY (VARIANTS.md). Writes research/residual/train_choice.json.

    cd research && .venv/bin/python residual/tune.py

Loads july-train alone (no other tape is read), runs every pre-declared grid prequentially from each variant's init,
picks one champion per family and one overall champion by july-train L90, and records the choice together with the
sha256 of VARIANTS.md. evaluate.py refuses to run if that hash no longer matches.
"""
from __future__ import annotations

import datetime as dt
import hashlib
import itertools
import json
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import common as C  # noqa: E402
from predictors import Spec, run_variant  # noqa: E402

E = C.E
FEATS = ["full", "core"]
GRIDS = {
    "D0E": [Spec("D0E", eta=e, feat=f, gamma=g) for e, f, g in itertools.product([0.00125, 0.0025, 0.005, 0.01], FEATS, [0.0005, 0.001])],
    "D0L": [Spec("D0L", eta=e, feat=f, gamma=g) for e, f, g in itertools.product([0.00125, 0.0025, 0.005, 0.01], FEATS, [0.0005, 0.001])],
    "R1": [Spec("R1", eta=e, feat=f, gamma=g) for e, f, g in itertools.product([0.0003125, 0.000625, 0.00125, 0.0025, 0.005], FEATS, [None, 0.0005, 0.001])],
    "R2": [Spec("R2", eta=e, feat=f, gamma=g) for e, f, g in itertools.product([0.0003125, 0.000625, 0.00125, 0.0025, 0.005], FEATS, [None, 0.0005, 0.001])],
    "S1": [Spec("S1", eta=e, feat=f, res=r, gamma=g) for e, f, r, g in itertools.product([0.000625, 0.00125, 0.0025, 0.005, 0.01], FEATS, [True, False], [0.0005, 0.001])],
    "H1": [Spec("H1", beta=b, alpha=a, scope=s, gamma=g) for b, a, s, g in itertools.product([10, 30, 100, 300, 1000], [0.0, 0.01], ["market", "pooled"], [None, 0.001])],
}
FAMILIES = ["D0E", "D0L", "R1", "R2", "S1", "H1"]


def n_inputs(s: Spec) -> int:
    return (32 if s.with_x else 0) + (6 if s.feat == "core" else 10) + (1 if s.with_c else 0) + (0 if s.gamma is None else 1)


def pick(rows: list[dict]) -> dict:
    """Lowest train L90; ties (1e-9) to the smaller eta, then fewer inputs."""
    return min(rows, key=lambda r: (round(r["L_train"], 9), r["spec"].get("eta", 0.0), r["n_inputs"]))


def sha256(p: str) -> str:
    return hashlib.sha256(open(p, "rb").read()).hexdigest()


def main():
    t0 = time.time()
    data = C.load(sets=("train",))
    assert set(data.sets) == {"train"}
    ys = [c.y for c in data.sets["train"]]
    L_cp, n = E.loss_sum([c.cp for c in data.sets["train"]], ys)
    L_cpw, _ = E.loss_sum([c.cpw for c in data.sets["train"]], ys)
    print(f"july-train: {n} labels, CP* L90 {L_cp:.4f}, CPw L90 {L_cpw:.4f}", flush=True)
    grid, champs, runs = {}, {}, {}
    for fam in FAMILIES:
        rows = []
        experts = None
        if fam == "H1":
            experts = {"esn": runs["D0E"], "lin": runs["D0L"]}
        for s in GRIDS[fam]:
            r = run_variant(s, data, ("train",), experts)
            L, _ = E.loss_sum(r["train"]["q"], ys)
            rows.append({"spec": s.to_dict(), "L_train": L, "ratio_cp_train": L / L_cp, "n_inputs": n_inputs(s)})
        grid[fam] = rows
        best = pick(rows)
        champs[fam] = best
        runs[fam] = run_variant(Spec.from_dict(best["spec"]), data, ("train",),
                                {"esn": runs["D0E"], "lin": runs["D0L"]} if fam == "H1" else None)
        print(f"{fam}: {len(rows)} configs; champion {best['spec']['name']} L90 {best['L_train']:.4f} "
              f"(x{best['ratio_cp_train']:.4f} CP*)  [{time.time() - t0:.0f}s]", flush=True)
    overall = min(FAMILIES, key=lambda f: (round(champs[f]["L_train"], 9), FAMILIES.index(f)))
    # sanity: the S0.1 spec head and LIN are inside the D0 grids' code path (same eta/gamma, full features)
    s01 = {}
    for s in (Spec("D0E", eta=0.01, feat="full", gamma=0.001), Spec("D0L", eta=0.005, feat="full", gamma=0.001)):
        r = run_variant(s, data, ("train",))
        s01[s.name] = E.loss_sum(r["train"]["q"], ys)[0]
    out = {
        "created_utc": dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds"),
        "variants_md_sha256": sha256(os.path.join(HERE, "VARIANTS.md")),
        "note": "chosen on july-train only; no other tape was loaded by tune.py",
        "H": C.H, "leakShift": C.LEAK, "labels_train": n,
        "L_train": {"cp": L_cp, "cpw": L_cpw},
        "sanity_s01_reproduction_L_train": {**s01, "expected_s01": {"esn": 35.0225, "lin": 35.9264}},
        "grid": grid,
        "family_champions": {f: champs[f] for f in FAMILIES},
        "overall_champion": {"family": overall, **champs[overall]},
        "configs_per_family": {f: len(GRIDS[f]) for f in FAMILIES},
    }
    json.dump(out, open(os.path.join(HERE, "train_choice.json"), "w"), indent=1, default=float)
    print(f"overall champion (july-train): {overall}: {champs[overall]['spec']['name']} "
          f"L90 {champs[overall]['L_train']:.4f} = x{champs[overall]['ratio_cp_train']:.4f} CP*", flush=True)
    print("S0.1 reproduction:", s01, flush=True)
    print(f"done in {time.time() - t0:.0f}s")


if __name__ == "__main__":
    main()
