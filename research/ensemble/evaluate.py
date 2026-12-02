"""S0.1c out-of-sample evaluation (VARIANTS.md sections 1-5 and 7). Writes research/ensemble/results.json and
cache/eval_runs.pkl (forecasts and gate states for vault.py).

    cd research && .venv/bin/python ensemble/evaluate.py      # about 10 minutes

Refuses to run unless VARIANTS.md still has the sha256 recorded in train_choice.json (ens_common.unlock_oos).
"""
from __future__ import annotations

import copy
import datetime as dt
import json
import math
import os
import pickle
import sys
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import ens_common as C  # noqa: E402
import evidence as EV  # noqa: E402
import metrics as MT  # noqa: E402
import predictors as P  # noqa: E402

E = C.E
H = C.H
T0 = time.time()
PREDS = ["persist", "cpstar", "cp1", "cp2", "cp3", "esn", "lin", "spec", "hcp", "hall", "halla", "halla_b30"]
FRZ = ["esn_frz", "lin_frz", "hcp_frz", "hall_frz", "halla_frz", "halla_frzh"]
PAIRS = [("halla", "cp1"), ("hall", "cp1"), ("hcp", "cp1"), ("esn", "cp1"), ("lin", "cp1"), ("cpstar", "cp1"),
         ("cp2", "cp1"), ("cp3", "cp1"), ("persist", "cp1"), ("spec", "cp1"), ("halla_b30", "cp1"),
         ("halla", "cpstar"), ("hall", "cpstar"), ("hcp", "cpstar"), ("esn", "cpstar"), ("lin", "cpstar"), ("cp1", "cpstar"),
         ("hall", "hcp"), ("halla", "hcp"), ("halla", "hall"), ("esn", "lin"),
         ("esn", "esn_frz"), ("lin", "lin_frz"), ("hcp", "hcp_frz"), ("hall", "hall_frz"), ("halla", "halla_frz"),
         ("halla", "halla_frzh")]
GATES = {"G0": EV.GateCfg("G0", ratio_open=1.05, ratio_close=1.10),
         "G1": EV.GateCfg("G1"),
         "G2": EV.GateCfg("G2", win_blocks=16),
         "G3": EV.GateCfg("G3", open_band=(0.85, 0.95), stay_band=(0.80, 0.98)),
         "G4": EV.GateCfg("G4", floor_per_h=0)}
EPROC = {"calib_d0.02": ("calib", 0.12), "calib_d0.05": ("calib", 0.15), "noninf_m0.05": ("noninf", 0.05),
         "noninf_m0.02": ("noninf", 0.02), "scaled_vs_cpstar": ("scaled", "cpstar"), "scaled_vs_cpg": ("scaled", "cp1")}
PRIMARY_EP = ["calib_d0.02", "noninf_m0.05", "scaled_vs_cpstar", "scaled_vs_cpg"]  # nulls computed for these
STREAM_Q = ["halla", "cp1", "cpstar", "lin", "hall", "halla_b30"]


def log(*a):
    print(f"[{time.time() - T0:5.0f}s]", *a, flush=True)


def strip(o):
    return E.strip(o)


# ---------------------------------------------------------------------------------------------------------------------
# Bank clusters and fresh-hour masks
# ---------------------------------------------------------------------------------------------------------------------

def clusters_of(metas: list[dict], idx: list[int]) -> list[list[int]]:
    """Connected components of calendar-overlapping windows, as lists of episode indices in start order."""
    order = sorted(idx, key=lambda i: (metas[i]["from"], i))
    out, end = [], None
    for i in order:
        if out and metas[i]["from"] < end:
            out[-1].append(i)
            end = max(end, metas[i]["to"])
        else:
            out.append([i])
            end = metas[i]["to"]
    return out


def fresh_mask(c, earlier: list[dict]) -> np.ndarray:
    m = np.ones(c.y.shape, bool)
    t = c.t
    for a in earlier:
        cov_t = (t >= a["from"]) & (t <= a["to"])
        for j, mid in enumerate(c.ids):
            if mid in a["ids"]:
                m[cov_t, j] = False
    return m


def run_clusters(ctxs, idx, entry: P.State):
    metas = [c.meta for c in ctxs]
    cl = clusters_of(metas, idx)
    order, fcs, masks, groups, first = [], [], [], [], []
    st = entry
    for g, members in enumerate(cl):
        ends = []
        for p, i in enumerate(members):
            s_i = copy.deepcopy(st)
            fcs.append(P.run_tape(ctxs[i], s_i))
            ends.append(s_i)
            masks.append(fresh_mask(ctxs[i], [metas[j] for j in members[:p]]))
            order.append(i)
            groups.append(g)
            first.append(p == 0)
        st = P.merge_cluster(st, ends, [metas[i] for i in members])
    return {"order": order, "fc": fcs, "masks": masks, "groups": groups, "first": first, "n_clusters": len(cl),
            "end_state": st}


# ---------------------------------------------------------------------------------------------------------------------
# Per-set evaluation
# ---------------------------------------------------------------------------------------------------------------------

def stack(fcs, k):
    return [f[k] for f in fcs]


def eval_losses(ctxs, fcs, masks=None, groups=None, boot="block") -> dict:
    ys = MT.masked_y(ctxs, masks)
    have = [p for p in PREDS + FRZ if p in fcs[0]]
    out = {"n_tapes": len(ctxs), "labels": None, "L": {}, "ratio": {}, "coverage": {}}
    for p in have:
        out["L"][p], out["labels"] = MT.L(ys, stack(fcs, p))
    for a, b in PAIRS:
        if a in fcs[0] and b in fcs[0]:
            qa, qb = stack(fcs, a), stack(fcs, b)
            out["ratio"][f"{a}/{b}"] = (MT.ratio_cluster(ys, qa, qb, groups) if boot == "cluster"
                                        else MT.ratio_block(ctxs, ys, qa, qb))
            if boot == "cluster" and a in ("halla", "hall", "esn") and b in ("cp1", "hcp"):
                out["ratio"][f"{a}/{b}|block"] = MT.ratio_block(ctxs, ys, qa, qb)
    for p in have:
        out["coverage"][p] = MT.coverage(ctxs, ys, stack(fcs, p))
    for k in ("P_hall", "P_halla", "P_halla_b30"):
        if k in fcs[0]:
            Ps = [f[k] for f in fcs]
            if masks is not None:  # summarise over scored market-ticks only
                Ps = [np.where(m[..., None], Pp, np.nan) for Pp, m in zip(Ps, masks)]
                flat = [Pp[~np.isnan(Pp[..., 0])][None] for Pp in Ps]
                Ps = [f for f in flat if f.size]
            out[f"weights_{k[2:]}"] = MT.weight_summary(Ps)
    return out


def weight_when(ctxs, fcs, key="P_halla", top=5) -> list:
    rows = []
    for c, f in zip(ctxs, fcs):
        net = f[key][..., 3:5].sum(-1)
        k, m = np.unravel_index(int(np.argmax(net)), net.shape)
        rows.append({"tape": c.name, "mean_net": float(net.mean()), "max_net": float(net.max()),
                     "max_at_utc": dt.datetime.fromtimestamp(int(c.t[k]), dt.timezone.utc).isoformat(timespec="minutes"),
                     "market": c.ids[m][:10]})
    return sorted(rows, key=lambda r: -r["mean_net"])[:top]


# ---------------------------------------------------------------------------------------------------------------------
# Gates and e-processes on a stream
# ---------------------------------------------------------------------------------------------------------------------

def ep_paths(s: EV.Stream) -> dict:
    out = {}
    for name, (kind, par) in EPROC.items():
        if kind == "calib":
            x = EV.x_calib(s, "halla", par)
        elif kind == "noninf":
            x = EV.x_noninf(s, "halla", "cp1", par)
        else:
            x = EV.x_scaled(s, "halla", par)
        out[name] = {"x": x, "path": EV.lanes(x, s.lane)}
    return out


def ep_report(s: EV.Stream, eps: dict, nulls: bool, offset_steps: int = 0, unit: str = "days") -> dict:
    """offset_steps: steps of the stream that precede this set (warm start); passages are reported from there."""
    rep = {}
    for name, e in eps.items():
        x, path = e["x"], e["path"]
        sub = path[offset_steps:]
        r = {"steps": int(len(sub)), "mean_bet": float(np.nanmean(x[offset_steps:])) if len(sub) else None,
             "log10E_end": float(sub[-1] / math.log(10)) if len(sub) else None,
             "log10E_max": float(sub.max() / math.log(10)) if len(sub) else None,
             "log10E_at_start": float(path[offset_steps - 1] / math.log(10)) if offset_steps else 0.0}
        for thr in (10, 20, 40):
            fp = EV.first_passage(sub, thr)
            if fp is None:
                r[f"first_{thr}"] = None
            elif unit == "days":
                r[f"first_{thr}"] = fp * C.TICK / 86400
            else:
                r[f"first_{thr}"] = int(s.step_T[offset_steps + fp])
        if nulls and name in PRIMARY_EP and len(sub):
            kind, par = EPROC[name]
            xs = x[offset_steps:]
            lane = s.lane[offset_steps:]
            cnt = s.counts()[offset_steps:]
            r["nulls"] = EV.null_false_open(xs, lane, kind, counts=cnt, p0=par if kind == "calib" else None)
        rep[name] = r
    return rep


def gate_report(s: EV.Stream, offset_steps: int = 0, unit: str = "days") -> dict:
    rep = {}
    for gname, g in GATES.items():
        for board, (qm, qref, qref2) in {"B": ("halla", "cp1", None), "D": ("cp1", "cp1", None)}.items():
            if gname == "G0":
                if board == "D":
                    continue
                qref, qref2 = "cpstar", "lin"
            r = EV.gate_run(s, qm, qref, g, qref2)
            o = r["open"][offset_steps:]
            reason = r["reason"][offset_steps:]
            S = len(o)
            days = S * C.TICK / 86400
            sw = int(np.sum(o[1:] != o[:-1]))
            fo = int(np.argmax(o)) if o.any() else None
            out = {"open_share": float(o.mean()) if S else None, "switches": sw, "switches_per_day": sw / days if days else None,
                   "share_no_evidence": float((reason == 1).mean()) if S else None,
                   "share_miscalibrated": float((reason == 3).mean()) if S else None,
                   "share_inferior": float((reason == 2).mean()) if S else None,
                   "open_at_start": bool(o[0]) if S else None,
                   "window_cov_p05_p95": r["window_cov_p05_p95"]}
            if fo is None:
                out["first_open"] = None
            elif unit == "days":
                out["first_open"] = fo * C.TICK / 86400
            else:
                out["first_open"] = int(s.step_T[offset_steps + fo])
            rep[f"{gname}|{board}"] = out
            rep[f"_{gname}|{board}"] = r["open"]
    return rep


def main():
    ch = C.unlock_oos()
    add = json.load(open(os.path.join(HERE, "addendum_record.json")))
    assert add["addendum_md_sha256"] == C.sha256(os.path.join(HERE, "ADDENDUM.md")), "ADDENDUM.md changed"
    cfg = P.Cfg.from_choice(ch)
    data = C.load(C.SETS)
    S = data.sets
    log(f"loaded: bank episodes {len(S['bank'])}")
    res = {"created_utc": dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds"),
           "variants_md_sha256": ch["variants_md_sha256"], "addendum_md_sha256": add["addendum_md_sha256"],
           "chosen": ch["chosen"], "gate_option": ch["gate_option"]["chosen"]}

    # ---------------- runs
    st = P.init_state(cfg, data.scaler)
    fc_train = P.run_tape(S["train"][0], st)
    P.freeze(st)
    S_train = copy.deepcopy(st)
    fc_hold = P.run_tape(S["hold"][0], st)
    S_hold = copy.deepcopy(st)
    fc_kelp = P.run_tape(S["kelp"][0], copy.deepcopy(S_train))
    fc_kelp_s01 = P.run_tape(S["kelp"][0], copy.deepcopy(S_hold))
    fc_kelp_cold = P.run_tape(S["kelp"][0], P.init_state(cfg, data.scaler))
    log("july and KelpDAO runs done")
    bank = S["bank"]
    stb = copy.deepcopy(S_hold)
    fc_old = [P.run_tape(c, stb) for c in bank]
    log("bank-old done")
    tr_from, ho_to = S["train"][0].meta["from"], S["hold"][0].meta["to"]
    metas = [c.meta for c in bank]
    clean_idx = [i for i, m in enumerate(metas) if m["to"] < tr_from or m["from"] > ho_to]
    causal_idx = [i for i in clean_idx if metas[i]["from"] > ho_to]
    rc = run_clusters(bank, clean_idx, copy.deepcopy(S_hold))
    log(f"bank-clean done: {len(clean_idx)} episodes, {rc['n_clusters']} clusters")
    ru = run_clusters(bank, causal_idx, copy.deepcopy(S_hold))
    log(f"bank-causal done: {len(causal_idx)} episodes, {ru['n_clusters']} clusters")
    res["bank_protocols"] = {
        "old": {"episodes": len(bank)},
        "clean": {"episodes": len(clean_idx), "clusters": rc["n_clusters"], "excluded_july_span": len(bank) - len(clean_idx),
                  "multi_episode_clusters": int(sum(1 for g in set(rc["groups"]) if rc["groups"].count(g) > 1)),
                  "labels_all": int(sum((~np.isnan(bank[i].y)).sum() for i in rc["order"])),
                  "labels_fresh": int(sum(((~np.isnan(bank[i].y)) & m).sum() for i, m in zip(rc["order"], rc["masks"])))},
        "causal": {"episodes": len(causal_idx), "clusters": ru["n_clusters"],
                   "first_onset_utc": dt.datetime.fromtimestamp(min(metas[i]["onset"] for i in causal_idx), dt.timezone.utc).isoformat()
                   if causal_idx else None,
                   "labels_fresh": int(sum(((~np.isnan(bank[i].y)) & m).sum() for i, m in zip(ru["order"], ru["masks"])))}}

    # ---------------- losses, ratios, coverage, weights
    sets = {}
    sets["train"] = eval_losses(S["train"], [fc_train])
    sets["hold"] = eval_losses(S["hold"], [fc_hold])
    sets["kelp"] = eval_losses(S["kelp"], [fc_kelp])
    sets["kelp_s01order"] = eval_losses(S["kelp"], [fc_kelp_s01])
    sets["bank_old"] = eval_losses(bank, fc_old)
    log("july/kelp/bank-old metrics done")
    cc = [bank[i] for i in rc["order"]]
    sets["bank_clean"] = eval_losses(cc, rc["fc"], rc["masks"], rc["groups"], "cluster")
    cu = [bank[i] for i in ru["order"]]
    sets["bank_causal"] = eval_losses(cu, ru["fc"], ru["masks"], ru["groups"], "cluster")
    log("bank-clean/causal metrics done")
    res["sets"] = sets
    res["weights_when"] = {"hold": weight_when(S["hold"], [fc_hold]), "kelp": weight_when(S["kelp"], [fc_kelp]),
                           "bank_clean": weight_when(cc, rc["fc"]), "bank_clean_b30": weight_when(cc, rc["fc"], "P_halla_b30"),
                           "hold_b30": weight_when(S["hold"], [fc_hold], "P_halla_b30")}

    # ---------------- KelpDAO onset weights
    kc = S["kelp"][0]
    t = kc.t
    day0 = dt.datetime.fromtimestamp(int(t[0]), dt.timezone.utc).replace(hour=0, minute=0, second=0)
    ts = lambda h, m: int((day0 + dt.timedelta(hours=h, minutes=m)).timestamp())  # noqa: E731
    k19, k2015 = int(np.searchsorted(t, ts(19, 0))), int(np.searchsorted(t, ts(20, 15), side="right")) - 1
    k17 = int(np.searchsorted(t, ts(17, 0)))
    onset = {"ticks": {"17:00": k17, "19:00": k19, "20:15": k2015}, "markets": kc.ids, "roles": ["M1", "M2", "L"]}
    for key in ("P_halla", "P_halla_b30", "P_hall"):
        Pk = fc_kelp[key]
        pre, shock = Pk[k17:k19].mean(0), Pk[k19:k2015 + 1].mean(0)
        traj = {int(k): Pk[k].round(4).tolist() for k in range(k17, k2015 + 1, 6)}
        onset[key] = {"mean_before": pre.tolist(), "mean_shock": shock.tolist(), "trajectory": traj,
                      "min_shock": Pk[k19:k2015 + 1].min(0).tolist(), "max_shock": Pk[k19:k2015 + 1].max(0).tolist()}
    onset["q_trajectory"] = {int(k): {n: fc_kelp[n][k].round(4).tolist() for n in ("cp1", "cp3", "esn", "lin", "halla")}
                             | {"u": kc.u[k].round(4).tolist(), "uh": kc.tf.uh[k].round(4).tolist()}
                             for k in range(k17, k2015 + 1, 6)}
    res["kelp_onset"] = onset

    # ---------------- streams, gates, e-processes
    def stream(ctxs, fcs, masks=None):
        return EV.build_stream(ctxs, {n: stack(fcs, n) for n in STREAM_Q}, masks)

    s_tr = stream(S["train"], [fc_train])
    s_ho = stream(S["hold"], [fc_hold])
    s_ke = stream(S["kelp"], [fc_kelp])
    s_kc = stream(S["kelp"], [fc_kelp_cold])
    s_kb = EV.concat_streams(s_tr, s_ke)
    s_bo = stream(bank, fc_old)
    s_bc = stream(cc, rc["fc"], rc["masks"])
    s_bu = stream(cu, ru["fc"], ru["masks"])
    gates, eps = {}, {}
    runs = {"train": (s_tr, 0, "days"), "hold": (s_ho, 0, "days"), "kelp_a": (s_ke, 0, "ticks"),
            "kelp_b": (s_kb, s_tr.S, "ticks"), "kelp_a0": (s_kc, 0, "ticks"), "bank_old": (s_bo, 0, "days"),
            "bank_clean": (s_bc, 0, "days"), "bank_causal": (s_bu, 0, "days")}
    keep = {}
    for nm, (s, off, unit) in runs.items():
        g = gate_report(s, off, unit)
        keep[nm] = {k: v for k, v in g.items() if k.startswith("_")}
        gates[nm] = {k: v for k, v in g.items() if not k.startswith("_")}
        e = ep_paths(s)
        keep[nm]["ep"] = {k: v["path"] for k, v in e.items()}
        eps[nm] = ep_report(s, e, nulls=nm not in ("kelp_a0",), offset_steps=off, unit=unit)
        log(f"gates and e-processes: {nm}")
    # KelpDAO crunch window: gate state over ticks 347..367 under each option
    crunch = {}
    for nm, s, off in (("kelp_a", s_ke, 0), ("kelp_b", s_kb, s_tr.S), ("kelp_a0", s_kc, 0)):
        ti = 0 if nm != "kelp_b" else 1
        for gk in ("G0|B", "G1|B", "G2|B", "G3|B", "G4|B", "G1|D"):
            arr = EV.per_tick(s, keep[nm]["_" + gk])[ti]
            crunch[f"{nm}|{gk}"] = {"open_at_347": bool(arr[347]), "share_open_347_367": float(arr[347:368].mean()),
                                    "first_open_tick": int(np.argmax(arr)) if arr.any() else None,
                                    "open_share_tape": float(arr.mean())}
    res["gates"] = gates
    res["kelp_crunch_gate"] = crunch
    res["eprocess"] = eps
    # EARNED recommendation (VARIANTS.md section 5)
    sets_chk = ["hold", "kelp_a", "kelp_b", "bank_old", "bank_clean", "bank_causal", "train"]

    def valid(name):
        bad = []
        for sn in sets_chk:
            nl = eps[sn][name].get("nulls")
            if nl is None:
                continue
            for nn in ("N1", "N2"):
                if nn in nl and nl[nn]["E>=10"] > 0.10:
                    bad.append(f"{sn}:{nn}={nl[nn]['E>=10']:.3f}")
        return bad

    rec = None
    checks = {}
    for cand in ("noninf_m0.05", "calib_d0.02", "scaled_vs_cpg"):
        b = valid(cand)
        checks[cand] = b
        if cand == "scaled_vs_cpg":  # the rule's unconditional fallback: its null rates are reported, not checked
            b = []
        if rec is None and not b:
            rec = cand
    res["earned_recommendation"] = {"chosen": rec, "validity_failures": checks}
    log("EARNED recommendation:", rec, checks)

    # ---------------- vault inputs: KelpDAO (S_train forecasts) and bank-clean first-of-cluster episodes
    def earned_ticks(nm, s, off, ti):
        cal = keep[nm]["_G1|B"]
        ev = EV.earned_state(keep[nm]["ep"][rec]) & cal
        return EV.per_tick(s, ev)[ti]

    vin = {"kelp": {}, "bank": {}}
    for nm, s, off, ti in (("kelp_a", s_ke, 0, 0), ("kelp_b", s_kb, s_tr.S, 1)):
        vin["kelp"][nm] = {"gate_b": EV.per_tick(s, keep[nm]["_G1|B"])[ti], "gate_d": EV.per_tick(s, keep[nm]["_G1|D"])[ti],
                           "earned_b": earned_ticks(nm, s, off, ti)}
    vin["kelp"]["q_b"], vin["kelp"]["q_d"] = fc_kelp["halla"], fc_kelp["cp1"]
    gb = EV.per_tick(s_bc, keep["bank_clean"]["_G1|B"])
    gd = EV.per_tick(s_bc, keep["bank_clean"]["_G1|D"])
    eb = EV.per_tick(s_bc, EV.earned_state(keep["bank_clean"]["ep"][rec]) & keep["bank_clean"]["_G1|B"])
    sel = [j for j, f in enumerate(rc["first"]) if f]
    vin["bank"] = {"names": [cc[j].name for j in sel], "q_b": [rc["fc"][j]["halla"] for j in sel],
                   "q_d": [rc["fc"][j]["cp1"] for j in sel], "gate_b": [gb[j] for j in sel], "gate_d": [gd[j] for j in sel],
                   "earned_b": [eb[j] for j in sel], "groups": [rc["groups"][j] for j in sel]}
    vin["train"] = {"q_b": fc_train["halla"], "q_d": fc_train["cp1"],
                    "gate_b": EV.per_tick(s_tr, keep["train"]["_G1|B"])[0], "gate_d": EV.per_tick(s_tr, keep["train"]["_G1|D"])[0],
                    "earned_b": EV.per_tick(s_tr, EV.earned_state(keep["train"]["ep"][rec]) & keep["train"]["_G1|B"])[0]}
    vin["earned_process"] = rec
    os.makedirs(C.CACHE, exist_ok=True)
    pickle.dump(vin, open(os.path.join(C.CACHE, "eval_runs.pkl"), "wb"))
    pickle.dump({"kelp": fc_kelp, "kelp_cold": fc_kelp_cold, "hold": fc_hold, "train": fc_train,
                 "ep_paths": {k: v["ep"] for k, v in keep.items()}},
                open(os.path.join(C.CACHE, "eval_fc.pkl"), "wb"))
    json.dump(strip(res), open(os.path.join(HERE, "results.json"), "w"), indent=1, default=float)
    log("written results.json")


if __name__ == "__main__":
    main()
