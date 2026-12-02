"""Render the S0.1b result tables (markdown) from results.json and train_choice.json, to stdout.

    cd research && .venv/bin/python residual/report_tables.py > /tmp/tables.md
"""
from __future__ import annotations

import json
import os

HERE = os.path.dirname(os.path.abspath(__file__))
FAM = ["D0E", "D0L", "R1", "R2", "S1", "H1"]
SETS = [("train", "july-train"), ("hold", "july-holdout"), ("kelp", "kelpdao"), ("bank", "bank-v0")]


def ci(r):
    if not r:
        return "n/a"
    return f"{r['ratio']:.3f} [{r['lo']:.3f}, {r['hi']:.3f}]"


def f3(v, nd=3):
    return "n/a" if v is None else f"{v:.{nd}f}"


def main():
    R = json.load(open(os.path.join(HERE, "results.json")))
    T = json.load(open(os.path.join(HERE, "train_choice.json")))
    ch = R["choice"]
    out = []
    p = out.append
    p("### Train grid summary (july-train, prequential L90; CP* = %.4f, CPw = %.4f)\n" % (T["L_train"]["cp"], T["L_train"]["cpw"]))
    p("| Family | configs | champion (chosen on july-train) | L90 train | x CP* train |")
    p("|---|---|---|---|---|")
    for f in FAM:
        c = T["family_champions"][f]
        p(f"| {f} | {T['configs_per_family'][f]} | `{c['spec']['name']}` | {c['L_train']:.4f} | {c['ratio_cp_train']:.4f} |")
    p("")
    p("### Model/CP* L90 ratio, 95% block-bootstrap CI (blocks of 64, stratified by market)\n")
    p("| Family champion | " + " | ".join(n for _, n in SETS) + " |")
    p("|---|" + "---|" * len(SETS))
    for f in FAM:
        fr = R["families"][f]
        tag = " (overall)" if f == ch["overall"] else ""
        p(f"| {f}{tag} | " + " | ".join(ci(fr[s]["ratios"]["model/cp"]) for s, _ in SETS) + " |")
    p("")
    for key, title in (("model/cpw", "Model/CPw (CP* with gamma 0.0005, the budget-matched grid's best)"),
                       ("model/frozen", "Model/FROZEN (the same variant's end-of-warm-up copy)"),
                       ("frozen/cp", "FROZEN/CP*"),
                       ("model/s01_model", "Model/S0.1 model")):
        p(f"#### {title}\n")
        p("| Family | " + " | ".join(n for _, n in SETS) + " |")
        p("|---|" + "---|" * len(SETS))
        for f in FAM:
            fr = R["families"][f]
            p(f"| {f} | " + " | ".join(ci(fr[s]["ratios"].get(key)) for s, _ in SETS) + " |")
        p("")
    p("### Coverage of q90* (target 0.90)\n")
    p("| Family | set | pooled | per-market min-max (n>=200) | u>=0.95 | large flow (4 ticks) | FROZEN pooled |")
    p("|---|---|---|---|---|---|---|")
    for f in FAM + ["cp", "cpw", "s01_model"]:
        for s, n in SETS:
            if f in FAM:
                cv = R["families"][f][s]["coverage"]
                fz = R["families"][f][s].get("coverage_frozen")
            else:
                cv = R["reference"][s][f]["coverage"]
                fz = None
            p(f"| {f} | {n} | {f3(cv['all']['cov'])} | {f3(cv['per_market_min'])}-{f3(cv['per_market_max'])} ({cv['per_market_n']}) | "
              f"{f3(cv['u>=0.95']['cov'])} | {f3(cv['large_flow']['cov'])} (n={cv['large_flow']['n']}) | {f3(fz['cov']) if fz else 'n/a'} |")
    p("")
    p("### Event metrics (crossing of 0.99 after >= 1 h below; alarm = q* >= tau)\n")
    p("| Predictor | set | events | recall >=12 min @0.95 | FAH/market-day @0.95 | recall >=12 min @0.99 | FAH/market-day @0.99 |")
    p("|---|---|---|---|---|---|---|")
    for f in FAM + ["cp", "cpw", "s01_model"]:
        for s, n in SETS:
            d = R["families"][f][s]["decisions"] if f in FAM else R["reference"][s][f]["decisions"]
            a, b = d["0.95"], d["0.99"]
            p(f"| {f} | {n} | {a['events']} | {f3(a['recall_lead12'], 2)} | {f3(a['fah_per_market_day'], 2)} | "
              f"{f3(b['recall_lead12'], 2)} | {f3(b['fah_per_market_day'], 2)} |")
    p("")
    p("### bank-v0 episode onsets on the episode market (recall with >= 12 min lead)\n")
    p("| Predictor | all @0.95 | all @0.99 | fast @0.95 | fast @0.99 | slow @0.95 | slow @0.99 |")
    p("|---|---|---|---|---|---|---|")
    for f in FAM + ["cp", "s01_model"]:
        o = R["families"][f]["bank"]["onsets"] if f in FAM else R["reference"]["bank"][f]["onsets"]
        p(f"| {f} | " + " | ".join(f3(o[f'{st}|{t}']['recall_lead12'], 2) for st in ("all", "fast", "slow") for t in (0.95, 0.99)) + " |")
    p("")
    p("### E-process against CP*, every family champion (observed; min_j log10 E_j at the end, and whether it reached 10)\n")
    p("| Family | " + " | ".join(f"{n} spec / scaled" for _, n in SETS) + " |")
    p("|---|" + "---|" * len(SETS))
    for f in FAM:
        fr = R["families"][f]
        cells = []
        for s, _ in SETS:
            a, b = fr[s]["eprocess_spec"], fr[s]["eprocess_scaled"]
            cells.append(f"{a['log10E_min_end']:.3f} / {b['log10E_min_end']:.3f}{' (E>=10)' if b['reached_10'] else ''}")
        p(f"| {f} | " + " | ".join(cells) + " |")
    p("")
    if "gate" in R:
        p("### Gate analysis, overall champion\n")
        p("| set | days | windows | share L<=1.05 CP* | share L<=1.00 CP* | share L<=1.05 min(CP*, D0-LIN) | median window ratio | "
          "no hysteresis: switches/day, open share | hysteresis: switches/day, open share | S0.1 model check: share <= 1.05 min(CP*, LIN) |")
        p("|---|---|---|---|---|---|---|---|---|---|")
        for s, n in SETS:
            g = R["gate"][s]["champion"]
            c = R["gate"][s]["s01_model_check"]
            nh, hy = g["no_hysteresis"], g["hysteresis"]
            p(f"| {n} | {g['days']:.1f} | {g['windows']} | {f3(g['share_loss_le_1.05cp'])} | {f3(g['share_loss_le_1.00cp'])} | "
              f"{f3(g['share_loss_le_1.05min_cp_lin'])} | {f3(g['ratio_window_median'])} | {f3(nh['switches_per_day'], 2)}, {f3(nh['open_share'], 2)} | "
              f"{f3(hy['switches_per_day'], 2)}, {f3(hy['open_share'], 2)} | {f3(c['share_loss_le_1.05min_cp_lin'])} |")
        p("")
        p("#### Scaled-Delta e-process (DECIDE-4), overall champion\n")
        p("| set | labels | mean scaled Delta | min_j log10 E_j end | running max | reached 10 | days to 10 | false-open, sign-flip null (200 reps) | false-open, model = CP* |")
        p("|---|---|---|---|---|---|---|---|---|")
        for s, n in SETS:
            e = R["gate"][s]["eprocess"]
            sc = e["scaled"]
            p(f"| {n} | {sc['labels']} | {f3(sc['mean'], 4)} | {f3(sc['log10E_min_end'])} | {f3(sc['log10E_min_running_max'])} | "
              f"{sc['reached_10']} | {f3(sc['days_to_10'], 2)} | {f3(e['null_sign_flip']['false_open_rate'])} | 0 (no bet) |")
        p("")
        p("#### Power, S0.1 method (re-centred block resampling; scaled variant, edge in scaled units)\n")
        keys = None
        for s, n in SETS:
            ps = R["gate"][s]["eprocess"]["power_s01_method"].get("power_scaled", {})
            if not ps:
                continue
            if keys is None:
                keys = list(ps.keys())
                p("| set | " + " | ".join(keys) + " |")
                p("|---|" + "---|" * len(keys))
            p(f"| {n} | " + " | ".join(f"{ps[k]:.2f}" for k in keys) + " |")
        p("")
    if "fixed_point" in R and "train" in R["fixed_point"]:
        p("### Fixed point (brain formats) against float, overall champion and its parts\n")
        p("| set | predictor | L float | L fixed | loss change | coverage float -> fixed | max abs dq |")
        p("|---|---|---|---|---|---|---|")
        for s, n in SETS:
            for k in ("champion", "D0E", "D0L", "cp"):
                v = R["fixed_point"][s][k]
                p(f"| {n} | {k} | {v['L_float']:.4f} | {v['L_fixed']:.4f} | {v['rel_loss_pct']:+.3f}% | "
                  f"{v['cov_float']:.4f} -> {v['cov_fixed']:.4f} | {v['max_abs_dq']:.2e} |")
        p("")
    if "posthoc" in R:
        ph = R["posthoc"]
        p("### Information only (ADDENDUM.md)\n")
        p("| Item | " + " | ".join(n for _, n in SETS) + " |")
        p("|---|" + "---|" * len(SETS))
        for fam, rep in ph["small_eta"].items():
            p(f"| {rep['chosen_on_train']} Model/CP* | " + " | ".join(ci(rep[s]["model/cp"]) for s, _ in SETS) + " |")
            p(f"| {rep['chosen_on_train']} Model/CPw | " + " | ".join(ci(rep[s]["model/cpw"]) for s, _ in SETS) + " |")
            p(f"| {rep['chosen_on_train']} coverage | " + " | ".join(f3(rep[s]['coverage']['cov']) for s, _ in SETS) + " |")
        fl = ph["floor_at_u"]
        p("| CP* floored at u / CP* | " + " | ".join(ci(fl[s]["cp_floor/cp"]) for s, _ in SETS) + " |")
        p("| champion floored / CP* floored | " + " | ".join(ci(fl[s]["champion_floor/cp_floor"]) for s, _ in SETS) + " |")
        p("| share of CP* forecasts below u | " + " | ".join(f3(fl[s]["share_cp_below_u"], 4) for s, _ in SETS) + " |")
        p("")
    if "grid_oos" in R:
        p("### Every grid configuration out of sample (information only; point Model/CP* ratios, no CI)\n")
        p("| configuration | july-train | july-holdout | kelpdao | bank-v0 | holdout x FROZEN | bank x FROZEN |")
        p("|---|---|---|---|---|---|---|")
        for row in R["grid_oos"]:
            p(f"| `{row['name']}` | {row['train']['model/cp']:.3f} | {row['hold']['model/cp']:.3f} | {row['kelp']['model/cp']:.3f} | "
              f"{row['bank']['model/cp']:.3f} | {f3(row['hold'].get('model/frozen'))} | {f3(row['bank'].get('model/frozen'))} |")
        p("")
    print("\n".join(out))


if __name__ == "__main__":
    main()
