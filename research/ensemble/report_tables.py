"""Render results.json, vault.json and train_choice.json into markdown tables (research/ensemble/tables.md).

    cd research && .venv/bin/python ensemble/report_tables.py
"""
from __future__ import annotations

import json
import os

HERE = os.path.dirname(os.path.abspath(__file__))
R = json.load(open(os.path.join(HERE, "results.json")))
V = json.load(open(os.path.join(HERE, "vault.json"))) if os.path.exists(os.path.join(HERE, "vault.json")) else None
T = json.load(open(os.path.join(HERE, "train_choice.json")))

NAMES = {"persist": "persistence", "cpstar": "CP\\* (g 0.001)", "cp1": "CPg = CP1", "cp2": "CP2", "cp3": "CP3",
         "esn": "ESN", "lin": "LIN", "spec": "S0.1-v2 model", "hcp": "HCP", "hall": "HALL", "halla": "**HALLA**",
         "halla_b30": "HALLA-b30 (addendum)", "esn_frz": "ESN-FRZ", "lin_frz": "LIN-FRZ", "hcp_frz": "HCP-FRZ",
         "hall_frz": "HALL-FRZ", "halla_frz": "HALLA-FRZ", "halla_frzh": "HALLA-FRZH"}
SETS = [("train", "july-train (in-sample)"), ("hold", "july-holdout"), ("kelp", "KelpDAO"), ("bank_clean", "bank-clean"),
        ("bank_causal", "bank-causal"), ("bank_old", "bank-old (S0.1 protocol)")]


def ci(r, bold_hi=True):
    if r is None:
        return "n/a"
    s = f"{r['ratio']:.3f} [{r['lo']:.3f}, {r['hi']:.3f}]"
    if bold_hi and r["hi"] < 1:
        return f"**{s}**"
    if r["lo"] > 1:
        return f"*{s}*"
    return s


def f(x, d=3):
    return "n/a" if x is None else f"{x:.{d}f}"


def table(head, rows):
    out = ["| " + " | ".join(head) + " |", "|" + "---|" * len(head)]
    out += ["| " + " | ".join(str(c) for c in r) + " |" for r in rows]
    return "\n".join(out)


def main():
    S = R["sets"]
    md = []
    ch = T["chosen"]
    md.append("## Choices on july-train\n")
    md.append(table(["Item", "Choice", "Train L90", "x CPg (train)"], [
        ["CPg", f"gamma {ch['cpg']['gamma']:g}, theta0 {ch['cpg']['theta0']:g}", f(T['L_train']['cpg'], 4), "1.000"],
        ["CP experts", f"gammas {', '.join(f'{g:g}' for g in ch['cp_gammas'])} (r = {ch['cp_ratio']})", "", ""],
        ["ESN", f"eta {ch['esn'][0]:g}, gamma {ch['esn'][1]:g}", f(T['L_train']['esn'], 4), f(T['L_train']['esn'] / T['L_train']['cpg'])],
        ["LIN", f"eta {ch['lin'][0]:g}, gamma {ch['lin'][1]:g}", f(T['L_train']['lin'], 4), f(T['L_train']['lin'] / T['L_train']['cpg'])],
        ["HCP", f"beta {ch['hcp'][0]:g}, alpha {ch['hcp'][1]:g}", f(T['L_train']['hcp'], 4), f(T['L_train']['hcp'] / T['L_train']['cpg'])],
        ["HALL", f"beta {ch['hall'][0]:.3g}, alpha {ch['hall'][1]:g}", f(T['L_train']['hall'], 4), f(T['L_train']['hall'] / T['L_train']['cpg'])],
        ["HALLA", f"beta {ch['halla'][0]:.3g}, alpha {ch['halla'][1]:g}, gamma_E {ch['halla'][2]:.3g}", f(T['L_train']['halla'], 4),
         f(T['L_train']['halla'] / T['L_train']['cpg'])],
        ["CP\\*", "gamma 0.001", f(T['L_train']['cpstar'], 4), f(T['L_train']['cpstar'] / T['L_train']['cpg'])],
        ["persistence", "q = u", f(T['L_train']['persist'], 4), f(T['L_train']['persist'] / T['L_train']['cpg'])],
        ["S0.1-v2 model", "eta 0.01, gamma 0.001, all features", f(T['L_train']['spec_esn'], 4), f(T['L_train']['spec_esn'] / T['L_train']['cpg'])],
    ]))
    md.append("")
    for name, g in T["grids"].items():
        md.append(f"- {name}: final grid {json.dumps(g['grid_final'])}; extensions {g['extensions']}; edges at the end {g['edges_at_end']}")
    md.append("")

    # Q1 ratios vs CPg
    md.append("## L90 / CPg [95% CI]\n")
    rows = []
    for p in ["halla", "hall", "hcp", "esn", "lin", "cp2", "cp3", "cpstar", "persist", "spec", "halla_b30"]:
        rows.append([NAMES[p]] + [ci(S[s]["ratio"].get(f"{p}/cp1")) for s, _ in SETS])
    md.append(table(["Predictor"] + [n for _, n in SETS], rows))
    md.append("\nKelpDAO in the S0.1 order (from S_hold): " + ", ".join(
        f"{NAMES[p]} {ci(S['kelp_s01order']['ratio'].get(f'{p}/cp1'))}" for p in ("halla", "hall", "hcp", "esn")))
    md.append("\n## L90 / CP\\* [95% CI]\n")
    rows = [[NAMES[p]] + [ci(S[s]["ratio"].get(f"{p}/cpstar")) for s, _ in SETS] for p in ["halla", "hall", "hcp", "esn", "lin", "cp1"]]
    md.append(table(["Predictor"] + [n for _, n in SETS], rows))
    md.append("\n## Probation and FROZEN ratios [95% CI]\n")
    prs = ["hall/hcp", "halla/hcp", "halla/hall", "esn/lin", "esn/esn_frz", "lin/lin_frz", "hcp/hcp_frz", "hall/hall_frz",
           "halla/halla_frz", "halla/halla_frzh"]
    rows = [[pr] + [ci(S[s]["ratio"].get(pr)) for s, _ in SETS[1:]] for pr in prs]
    md.append(table(["Ratio"] + [n for _, n in SETS[1:]], rows))
    md.append("\nBlock-bootstrap CIs on the cluster sets (for comparison with the cluster CIs): " + "; ".join(
        f"{s} {k.split('|')[0]} {ci(v)}" for s in ("bank_clean", "bank_causal") for k, v in S[s]["ratio"].items() if k.endswith("|block")))

    # Q2 coverage
    md.append("\n## Coverage of q\\* (target 0.90)\n")
    rows = []
    for p in ["halla", "hall", "hcp", "cp1", "cpstar", "esn", "lin", "halla_b30", "halla_frz"]:
        for s, nm in SETS[1:]:
            c = S[s]["coverage"].get(p)
            if c is None:
                continue
            rows.append([NAMES[p], nm, f(c["all"]["cov"]), f"{f(c['per_market_min'])}-{f(c['per_market_max'])} ({c['per_market_n']})",
                         f(c["u>=0.95"]["cov"]), f"{f(c['large_flow']['cov'])} (n={c['large_flow']['n']})"])
    md.append(table(["Predictor", "Set", "Pooled", "Per market (n >= 200)", "u >= 0.95", "Large flow"], rows))

    # Q3 weights
    md.append("\n## Hedge weight on the net (ESN + LIN; uniform share 0.4)\n")
    rows = []
    for k, lab in (("weights_halla", "HALLA"), ("weights_hall", "HALL"), ("weights_halla_b30", "HALLA-b30")):
        for s, nm in SETS:
            w = S[s].get(k)
            if not w:
                continue
            rows.append([lab, nm, f(w["net_mean"]), f"{f(w['net_p05'])} / {f(w['net_p50'])} / {f(w['net_p95'])}", f(w["net_max"]),
                         f(w["share_net_above_uniform"]), f(w["share_net_above_0.6"]), f"{f(w['esn_mean'])} / {f(w['lin_mean'])}",
                         " / ".join(f(x) for x in w["cp_means"])])
    md.append(table(["Ensemble", "Set", "Net mean", "p5 / p50 / p95", "Max", "Share > 0.4", "Share > 0.6", "ESN / LIN mean",
                     "CP1 / CP2 / CP3 mean"], rows))
    md.append("\nWhen (largest mean net weight): " + json.dumps(R["weights_when"], indent=None)[:3000])

    # KelpDAO onset
    ko = R["kelp_onset"]
    md.append(f"\n## KelpDAO onset (ticks {ko['ticks']})\n")
    for key in ("P_halla", "P_halla_b30"):
        rows = []
        for mi, role in enumerate(ko["roles"]):
            b, sh = ko[key]["mean_before"][mi], ko[key]["mean_shock"][mi]
            rows.append([role] + [f"{b[i]:.3f} -> {sh[i]:.3f}" for i in range(5)])
        md.append(f"{key[2:]} mean weight 17:00-19:00 -> 19:00-20:15\n")
        md.append(table(["Market", "CP1 (slow)", "CP2", "CP3 (fast)", "ESN", "LIN"], rows))
        md.append("")
        rows = [[k] + [" ".join(f"{x:.2f}" for x in v[mi]) for mi in range(3)] for k, v in ko[key]["trajectory"].items()]
        md.append(table(["Tick", "M1 (CP1 CP2 CP3 ESN LIN)", "M2", "L"], rows))
        md.append("")

    # Q4 gates
    md.append("\n## CALIBRATED gate\n")
    G = R["gates"]
    rows = []
    for gk in ("G0|B", "G1|B", "G2|B", "G3|B", "G4|B", "G1|D", "G2|D", "G3|D", "G4|D"):
        for s in ("train", "hold", "kelp_a", "kelp_b", "bank_old", "bank_clean", "bank_causal"):
            g = G[s].get(gk)
            if g is None:
                continue
            rows.append([gk, s, f(g["open_share"]), f(g["switches_per_day"], 2), str(g.get("open_at_start")), f(g["share_no_evidence"]), f(g["share_miscalibrated"]),
                         f(g["share_inferior"]), str(g["first_open"]), g["window_cov_p05_p95"]])
    md.append(table(["Rule|board", "Set", "Open share", "Switches/day", "Open at start", "No evidence", "Miscalibrated", "Inferior", "First open",
                     "Window cov p5-p95"], rows))
    md.append("\nKelpDAO crunch window:\n")
    rows = [[k] + [str(v[x]) if not isinstance(v[x], float) else f(v[x]) for x in ("first_open_tick", "open_at_347", "share_open_347_367",
                                                                                   "open_share_tape")]
            for k, v in R["kelp_crunch_gate"].items()]
    md.append(table(["Option|rule|board", "First open tick", "Open at 347", "Open share 347-367", "Open share (tape)"], rows))

    md.append("\n## EARNED e-processes\n")
    rows = []
    for s in ("train", "hold", "kelp_a", "kelp_b", "bank_old", "bank_clean", "bank_causal"):
        for e, r in R["eprocess"][s].items():
            nl = r.get("nulls", {})
            rows.append([e, s, f(r["mean_bet"], 4), f(r["log10E_at_start"], 2), f(r["log10E_end"], 2), f(r["log10E_max"], 2),
                         str(r["first_10"] if not isinstance(r["first_10"], float) else f(r["first_10"], 2)),
                         str(r["first_40"] if not isinstance(r["first_40"], float) else f(r["first_40"], 2)),
                         f(nl.get("N1", {}).get("E>=10")), f(nl.get("N2", {}).get("E>=10"))])
    md.append(table(["Process", "Set", "Mean bet", "log10 E start", "log10 E end", "log10 E max", "First E>=10", "First E>=40",
                     "N1 false open (10)", "N2 false open (10)"], rows))
    md.append(f"\nRecommendation: {json.dumps(R['earned_recommendation'])}")

    # Q5 vault
    if V:
        md.append("\n## Vault counterfactual\n")
        md.append(f"Floors: {V['floors']} (B idle on july-train {V['B_idle_train']:.2f}%); gate option {V['gate_option']}; "
                  f"EARNED process {V['earned_process']}\n")
        for key in [k for k in V if k.startswith(("july", "kelpdao", "bank"))]:
            tot = V[key]["total"]
            rows = [[a, f(v["stuck_min"], 1), v.get("tapes_with_stuck", ""), f(v["idle_pct"], 2), f(v["ext_ta_hours"], 3),
                     f(v.get("ext_net_ta_hours"), 3), v["runs"]] for a, v in tot.items()]
            d15 = V[key].get("D@0.15")
            if d15:
                rows.append(["D@0.15 (addendum)", f(d15["stuck_min"], 1), d15.get("tapes_with_stuck", ""), f(d15["idle_pct"], 2),
                             f(d15["ext_ta_hours"], 3), f(d15.get("ext_net_ta_hours"), 3), d15["runs"]])
            md.append(f"**{key}** (gate open share {V[key].get('gate_open_share')})\n")
            md.append(table(["Arm", "Stuck-min", "Tapes stuck", "Idle %", "Externality one-sided (TA-h)", "Externality net (TA-h)",
                             "Runs"], rows))
            if "paired_ci" in V[key]:
                md.append("\nPaired stuck-minute differences [95% CI]: " + "; ".join(
                    f"{k} {v['diff']:.1f} [{v['lo']:.1f}, {v['hi']:.1f}]" for k, v in V[key]["paired_ci"].items()))
            if "winners" in V[key]:
                w = V[key]["winners"]
                md.append("\nWinner rule: " + ", ".join(k for k, v in w.items() if v and k.split(">")[0] in ("B", "B-PRE", "D", "E", "C2")))
            md.append("")
    md.append("\n## Bank protocols\n")
    md.append(json.dumps(R["bank_protocols"], indent=1))
    open(os.path.join(HERE, "tables.md"), "w").write("\n".join(md) + "\n")
    print("written tables.md")


if __name__ == "__main__":
    main()
