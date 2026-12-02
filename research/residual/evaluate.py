"""S0.1b evaluation of the july-train choice (train_choice.json) on july-holdout, kelpdao and bank-v0.

    cd research && .venv/bin/python residual/evaluate.py          # writes research/residual/results.json

Order of work, so that nothing out of sample can feed back into a choice:
1. check that VARIANTS.md still has the sha256 recorded in train_choice.json;
2. run every family champion over july-train -> july-holdout -> kelpdao and july-train -> july-holdout -> bank-v0;
3. report ratios with CIs, coverage, event metrics, and the e-process for every family champion;
4. for the overall champion only: gate analysis, e-process power and nulls, fixed point against float;
5. information only (ADDENDUM.md and every grid configuration out of sample): reported, never used for the verdict.
"""
from __future__ import annotations

import hashlib
import json
import multiprocessing as mp
import os
import pickle
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import common as C  # noqa: E402
import metrics as MT  # noqa: E402
from predictors import Spec, run_variant  # noqa: E402

E = C.E
FAMILIES = ["D0E", "D0L", "R1", "R2", "S1", "H1"]
OOS = ("hold", "kelp", "bank")
T0 = time.time()


def log(*a):
    print(f"[{time.time() - T0:6.0f}s]", *a, flush=True)


def maxu(qs, ctxs):
    return [np.maximum(q, c.tf.u) for q, c in zip(qs, ctxs)]


def family_report(fam: str, run: dict, data) -> dict:
    out = {}
    for s in C.SETS:
        ctxs = data.sets[s]
        q = run[s]["q"]
        cp = [c.cp for c in ctxs]
        r = {"loss": MT.loss(ctxs, q)[0], "labels": MT.loss(ctxs, q)[1], "ratios": {}}
        r["ratios"]["model/cp"] = MT.ratio_ci(ctxs, q, cp)
        r["ratios"]["model/cpw"] = MT.ratio_ci(ctxs, q, [c.cpw for c in ctxs])
        if ctxs[0].s01.get("esn") is not None:
            r["ratios"]["model/s01_model"] = MT.ratio_ci(ctxs, q, [c.s01["esn"] for c in ctxs])
        if run[s].get("frz"):
            r["ratios"]["model/frozen"] = MT.ratio_ci(ctxs, q, run[s]["frz"])
            r["ratios"]["frozen/cp"] = MT.ratio_ci(ctxs, run[s]["frz"], cp)
            r["coverage_frozen"] = MT.coverage(ctxs, run[s]["frz"])["all"]
        r["coverage"] = MT.coverage(ctxs, q)
        r["decisions"] = MT.decisions(ctxs, q)
        if s == "bank":
            r["onsets"] = MT.onset_recall(ctxs, data.bank_names, q)
        d, den, _ = MT.delta_series(ctxs, cp, q)
        for key, seq in (("eprocess_spec", d), ("eprocess_scaled", MT.scaled(d, den))):
            r[key] = Mdl_ons(seq)
        out[s] = r
        log(f"  {fam} {s}: x{r['ratios']['model/cp']['ratio']:.3f} [{r['ratios']['model/cp']['lo']:.3f}, "
            f"{r['ratios']['model/cp']['hi']:.3f}] cov {r['coverage']['all']['cov']:.3f}")
    return out


def Mdl_ons(seq):
    import math
    ep = C.Mdl.ons_lanes(seq, C.H)
    path = ep["logE_min_path"]
    hit = np.nonzero(path >= math.log(10))[0]
    return {"labels": int((~np.isnan(seq)).sum()), "mean": float(np.nanmean(seq)) if np.isfinite(seq).any() else None,
            "log10E_min_end": float(ep["logE_end"].min() / math.log(10)),
            "log10E_min_running_max": float(path.max() / math.log(10)), "reached_10": bool(len(hit)),
            "days_to_10": float(hit[0] * E.TICK / 86400) if len(hit) else None}


def reference_report(data) -> dict:
    out = {}
    for s in C.SETS:
        ctxs = data.sets[s]
        r = {}
        for nm, qs in (("cp", [c.cp for c in ctxs]), ("cpw", [c.cpw for c in ctxs]),
                       ("s01_model", [c.s01.get("esn") for c in ctxs]), ("s01_lin", [c.s01.get("lin") for c in ctxs])):
            if qs[0] is None:
                continue
            r[nm] = {"loss": MT.loss(ctxs, qs)[0], "coverage": MT.coverage(ctxs, qs), "decisions": MT.decisions(ctxs, qs)}
            if s == "bank":
                r[nm]["onsets"] = MT.onset_recall(ctxs, data.bank_names, qs)
        r["cpw/cp"] = MT.ratio_ci(ctxs, [c.cpw for c in ctxs], [c.cp for c in ctxs])
        r["s01_model/cp"] = MT.ratio_ci(ctxs, [c.s01["esn"] for c in ctxs], [c.cp for c in ctxs])
        out[s] = r
    return out


# ---------------------------------------------------------------------------------------------------------------------
# Information only: every grid configuration out of sample (point ratios), in parallel
# ---------------------------------------------------------------------------------------------------------------------

_G = {}


def _grid_one(spec_d: dict) -> dict:
    data, experts = _G["data"], _G["experts"]
    s = Spec.from_dict(spec_d)
    r = run_variant(s, data, C.SETS, experts if s.family == "H1" else None)
    row = {"name": s.name}
    for st in C.SETS:
        ctxs = data.sets[st]
        L = MT.loss(ctxs, r[st]["q"])[0]
        Lc = MT.loss(ctxs, [c.cp for c in ctxs])[0]
        row[st] = {"model/cp": L / Lc}
        if r[st].get("frz"):
            row[st]["model/frozen"] = L / MT.loss(ctxs, r[st]["frz"])[0]
    return row


def grid_oos(choice: dict, data, experts: dict, procs: int = 8) -> list:
    specs = [row["spec"] for fam in FAMILIES for row in choice["grid"][fam]]
    _G["data"], _G["experts"] = data, experts
    ctx = mp.get_context("fork")
    with ctx.Pool(procs) as pool:
        rows = pool.map(_grid_one, specs, chunksize=1)
    return rows


# ---------------------------------------------------------------------------------------------------------------------

def main():
    choice = json.load(open(os.path.join(HERE, "train_choice.json")))
    sha = hashlib.sha256(open(os.path.join(HERE, "VARIANTS.md"), "rb").read()).hexdigest()
    assert sha == choice["variants_md_sha256"], "VARIANTS.md changed after the choice: the choice is void"
    os.makedirs(C.CACHE, exist_ok=True)
    data = C.load(C.SETS)
    log("data loaded:", {k: len(v) for k, v in data.sets.items()})
    champs = {f: Spec.from_dict(choice["family_champions"][f]["spec"]) for f in FAMILIES}
    overall = choice["overall_champion"]["family"]
    runs_p = os.path.join(C.CACHE, "champion_runs.pkl")
    if os.path.exists(runs_p) and pickle.load(open(runs_p, "rb")).get("sha") == sha:
        runs = pickle.load(open(runs_p, "rb"))["runs"]
        log("champion runs from cache")
    else:
        runs = {}
        for f in FAMILIES:
            runs[f] = run_variant(champs[f], data, C.SETS, {"esn": runs["D0E"], "lin": runs["D0L"]} if f == "H1" else None)
            log(f"ran {f}: {champs[f].name}")
        pickle.dump({"sha": sha, "runs": runs}, open(runs_p, "wb"))
    res = {"choice": {"overall": overall, "family_champions": {f: champs[f].name for f in FAMILIES},
                      "variants_md_sha256": sha, "train_choice_created_utc": choice["created_utc"]}}
    res["reference"] = reference_report(data)
    log("reference done")
    res["families"] = {}
    for f in FAMILIES:
        res["families"][f] = family_report(f, runs[f], data)
        if f in ("D0E", "D0L", "R1", "R2", "S1"):
            res["families"][f]["w_warm"] = np.asarray(runs[f]["w_warm"]).tolist()
    # verdict (pre-declared): overall champion, upper CI < 1 on july-holdout AND bank-v0
    ch = res["families"][overall]
    hi_h, hi_b = ch["hold"]["ratios"]["model/cp"]["hi"], ch["bank"]["ratios"]["model/cp"]["hi"]
    res["verdict"] = {"overall_champion": champs[overall].name, "hold_hi": hi_h, "bank_hi": hi_b,
                      "edge": bool(hi_h < 1.0 and hi_b < 1.0)}
    log("verdict:", res["verdict"])
    json.dump(E.strip(res), open(os.path.join(C.CACHE, "results.partial.json"), "w"), indent=1)

    # champion-only: gate analysis, e-process report
    q = {s: runs[overall][s]["q"] for s in C.SETS}
    lin = {s: runs["D0L"][s]["q"] for s in C.SETS}
    res["gate"] = {}
    for s in C.SETS:
        ctxs = data.sets[s]
        cp = [c.cp for c in ctxs]
        g = {"champion": MT.gate_analysis(ctxs, q[s], cp, lin[s]),
             "s01_model_check": MT.gate_analysis(ctxs, [c.s01["esn"] for c in ctxs], cp, [c.s01["lin"] for c in ctxs])}
        g["eprocess"] = MT.eprocess_report(ctxs, cp, q[s])
        res["gate"][s] = g
        log(f"gate {s}: share<=1.05 {g['champion']['share_loss_le_1.05cp']:.3f} | S0.1 check "
            f"{g['s01_model_check']['share_loss_le_1.05min_cp_lin']:.3f} | hyst sw/day "
            f"{g['champion']['hysteresis']['switches_per_day']:.2f} vs {g['champion']['no_hysteresis']['switches_per_day']:.2f}"
            f" | scaled E reached {g['eprocess']['scaled']['reached_10']} null flip {g['eprocess']['null_sign_flip']['false_open_rate']:.3f}")
    json.dump(E.strip(res), open(os.path.join(C.CACHE, "results.partial.json"), "w"), indent=1)

    # information only: ADDENDUM items
    res["posthoc"] = posthoc(choice, champs, runs, data, overall)
    json.dump(E.strip(res), open(os.path.join(C.CACHE, "results.partial.json"), "w"), indent=1)

    # fixed point of the overall champion
    res["fixed_point"] = fixed_point(champs, runs, data, overall)
    json.dump(E.strip(res), open(os.path.join(C.CACHE, "results.partial.json"), "w"), indent=1)

    # information only: every grid configuration out of sample
    res["grid_oos"] = grid_oos(choice, data, {"esn": runs["D0E"], "lin": runs["D0L"]})
    log("grid OOS done")
    json.dump(E.strip(res), open(os.path.join(HERE, "results.json"), "w"), indent=1)
    log("results.json written")


def posthoc(choice, champs, runs, data, overall) -> dict:
    out = {"note": "information only (ADDENDUM.md): cannot change the verdict or the champion"}
    tr = data.sets["train"]
    ys = [c.y for c in tr]
    ext = {}
    for fam in ("R1", "R2"):
        base = champs[fam]
        rows = []
        for eta in (1e-5, 2.5e-5, 5e-5, 1e-4):
            s = Spec(fam, eta=eta, feat=base.feat, gamma=base.gamma)
            r = run_variant(s, data, ("train",))
            rows.append({"name": s.name, "L_train": E.loss_sum(r["train"]["q"], ys)[0]})
        best = min(rows, key=lambda r: r["L_train"])
        sb = [s for s in (Spec(fam, eta=e, feat=base.feat, gamma=base.gamma) for e in (1e-5, 2.5e-5, 5e-5, 1e-4))
              if s.name == best["name"]][0]
        r = run_variant(sb, data, C.SETS)
        rep = {"train_grid": rows, "chosen_on_train": sb.name}
        for st in C.SETS:
            ctxs = data.sets[st]
            rep[st] = {"model/cp": MT.ratio_ci(ctxs, r[st]["q"], [c.cp for c in ctxs]),
                       "model/cpw": MT.ratio_ci(ctxs, r[st]["q"], [c.cpw for c in ctxs]),
                       "coverage": MT.coverage(ctxs, r[st]["q"])["all"]}
            if r[st].get("frz"):
                rep[st]["model/frozen"] = MT.ratio_ci(ctxs, r[st]["q"], r[st]["frz"])
        ext[fam] = rep
        log(f"posthoc {fam} small eta: {sb.name}: hold x{rep['hold']['model/cp']['ratio']:.3f} "
            f"[{rep['hold']['model/cp']['lo']:.3f},{rep['hold']['model/cp']['hi']:.3f}] bank x{rep['bank']['model/cp']['ratio']:.3f} "
            f"[{rep['bank']['model/cp']['lo']:.3f},{rep['bank']['model/cp']['hi']:.3f}]")
    out["small_eta"] = ext
    fl = {}
    for st in C.SETS:
        ctxs = data.sets[st]
        cp = [c.cp for c in ctxs]
        cpf = maxu(cp, ctxs)
        qf = maxu(runs[overall][st]["q"], ctxs)
        fl[st] = {"cp_floor/cp": MT.ratio_ci(ctxs, cpf, cp), "champion_floor/cp_floor": MT.ratio_ci(ctxs, qf, cpf),
                  "champion_floor/cp": MT.ratio_ci(ctxs, qf, cp), "coverage_cp_floor": MT.coverage(ctxs, cpf)["all"],
                  "coverage_champion_floor": MT.coverage(ctxs, qf)["all"],
                  "share_cp_below_u": float(np.mean(np.concatenate([(q < c.tf.u)[~np.isnan(c.y)] for q, c in zip(cp, ctxs)])))}
        log(f"posthoc floor {st}: champ_floor/cp_floor x{fl[st]['champion_floor/cp_floor']['ratio']:.3f} "
            f"[{fl[st]['champion_floor/cp_floor']['lo']:.3f},{fl[st]['champion_floor/cp_floor']['hi']:.3f}]; cp_floor/cp "
            f"x{fl[st]['cp_floor/cp']['ratio']:.4f}")
    out["floor_at_u"] = fl
    return out


def fixed_point(champs, runs, data, overall) -> dict:
    if overall != "H1":
        return {"skipped": f"fixed-point emulation implemented for H1 only; overall champion is {overall}"}
    from fixed_residual import run_fixed_h1
    t = time.time()
    fx = run_fixed_h1(data, champs["H1"], champs["D0E"], champs["D0L"])
    out = {"seconds": time.time() - t}
    for st in C.SETS:
        ctxs = data.sets[st]
        for nm, qf, qx in (("champion", runs[overall][st]["q"], fx["h1"][st]),
                           ("D0E", runs["D0E"][st]["q"], fx["experts"][st]["esn"]),
                           ("D0L", runs["D0L"][st]["q"], fx["experts"][st]["lin"]),
                           ("cp", [c.cp for c in ctxs], fx["cp"][st])):
            Lf, Lx = MT.loss(ctxs, qf)[0], MT.loss(ctxs, qx)[0]
            cf, cx = MT.coverage(ctxs, qf)["all"]["cov"], MT.coverage(ctxs, qx)["all"]["cov"]
            mx = max(float(np.abs(a - b).max()) for a, b in zip(qf, qx))
            out.setdefault(st, {})[nm] = {"L_float": Lf, "L_fixed": Lx, "rel_loss_pct": 100 * (Lx / Lf - 1),
                                          "cov_float": cf, "cov_fixed": cx, "max_abs_dq": mx}
        cpL = MT.loss(ctxs, [c.cp for c in ctxs])[0]
        out[st]["fixed_champion/cp"] = out[st]["champion"]["L_fixed"] / cpL
        log(f"fixed {st}: champion loss {out[st]['champion']['rel_loss_pct']:+.3f}% cov {out[st]['champion']['cov_float']:.4f}"
            f" -> {out[st]['champion']['cov_fixed']:.4f}")
    return out


if __name__ == "__main__":
    main()
