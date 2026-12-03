"""Render results.json, train_choice.json and addendum_choice.json into markdown tables (research/floor/tables.md).

    cd research && .venv/bin/python floor/report_tables.py

Refuses to run if VARIANTS.md or ADDENDUM.md changed since they were recorded.
"""
from __future__ import annotations

import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import floor_common as FC  # noqa: E402

R = json.load(open(os.path.join(HERE, "results.json")))
T = json.load(open(FC.CHOICE))
A = json.load(open(os.path.join(HERE, "addendum_choice.json")))
assert R["variants_md_sha256"] == T["variants_md_sha256"] == FC.sha256(FC.VARIANTS), "VARIANTS.md changed"
assert R["addendum_md_sha256"] == A["addendum_md_sha256"] == FC.sha256(FC.ADDENDUM), "ADDENDUM.md changed"

CELLS = [("july-holdout", "1"), ("july-holdout", "5"), ("kelpdao", "1"), ("kelpdao", "5"), ("bank-clean", "1"),
         ("bank-clean", "5"), ("bank-causal", "1"), ("bank-causal", "5")]
BANKC = [c for c in CELLS if c[0].startswith("bank")]
ROWS = ["A", "E", "C2", "F-ENS", "F-CPG", "F-NOW", "F-ESN", "FW-ENS", "FW-CPG", "F-ENS@C2", "F-CPG@C2", "F-NOW@C2",
        "FW-ENS@C2", "FW-CPG@C2"]
DYN = ["F-ENS", "F-CPG", "F-NOW", "F-ESN", "FW-ENS", "FW-CPG", "F-ENS@C2", "F-CPG@C2", "F-NOW@C2", "FW-ENS@C2", "FW-CPG@C2"]


def table(head, rows):
    out = ["| " + " | ".join(head) + " |", "|" + "---|" * len(head)]
    out += ["| " + " | ".join(str(c) for c in r) + " |" for r in rows]
    return "\n".join(out)


def cname(c):
    return f"{c[0]} {c[1]}x"


def ci(x, d=1, unit=""):
    s = f"{x['point']:+.{d}f}{unit} [{x['lo']:+.{d}f}, {x['hi']:+.{d}f}]"
    if x["hi"] < 0:
        return f"**{s}**"
    if x["lo"] > 0:
        return f"*{s}*"
    return s


def stat(arm, c, k, d=1):
    cell = R[c[0]][c[1]]
    p = cell["frontier_stats"][arm][k]
    if "boot" not in cell:
        return f"{p:+.{d}f}"
    b = cell["boot"]["arms"][arm][k]
    return ci({"point": p, "lo": b["lo"], "hi": b["hi"]}, d)


def pstat(a, b, c, k, d=1):
    cell = R[c[0]][c[1]]
    fs = cell["frontier_stats"]
    p = fs[a][k] - fs[b][k]
    if "boot" not in cell:
        return f"{p:+.{d}f}"
    x = cell["boot"]["pairs"][f"{a}-{b}"][k]
    return ci({"point": p, "lo": x["lo"], "hi": x["hi"]}, d)


def cfg_str(c):
    if "f" in c:
        return f"f {c['f']:.2f}"
    return f"scope {c['scope']}, u_thr {c['u_thr']:g}, f_lo {c['f_lo']:g}, delta {c['delta']:g}"


def main():
    md = ["# S0.1d tables (rendered from results.json, train_choice.json, addendum_choice.json)\n"]
    md.append(f"VARIANTS.md sha256 `{T['variants_md_sha256'][:16]}…`; ADDENDUM.md sha256 `{A['addendum_md_sha256'][:16]}…`; "
              f"episodes {json.dumps(R['episodes'])}; parity with S0.1c's cached forecasts: "
              f"{all(R['parity_with_s01c'].values())}.\n")

    md.append("## Choices on july-train\n")
    rows = []
    for src, fams in (("primary", T["families"]), ("addendum (information only)", A["families"])):
        for k, v in fams.items():
            tr = v["train"]
            rows.append([k, src, cfg_str(v["chosen"]), f"{v['J']:.4f}", f"{tr['1']['idle']:.2f}", f"{tr['5']['idle']:.2f}",
                         f"{tr['1']['ar']:.1f}", f"{tr['5']['ar']:.1f}", v["n_configs"],
                         "; ".join(e["extended"][0] if len(e["extended"]) == 1 else ", ".join(e["extended"]) for e in v["extensions"]) or "none",
                         ", ".join(f"{e['dim']} {e['edge']}" for e in v["edges_at_end"]) or "none"])
    md.append(table(["Arm", "Set", "Choice", "J", "idle 1x %", "idle 5x %", "AR 1x", "AR 5x", "configs", "extensions",
                     "edge at end"], rows))
    fr = T["static_frontier_train"]
    md.append("\nStatic frontier on july-train (f: idle %, AR minutes): 1x " + ", ".join(
        f"{fr['1']['f'][i]:.2f}: {fr['1']['idle'][i]:.2f}, {fr['1']['ar'][i]:.1f}" for i in range(0, 51, 5)) +
        "; 5x " + ", ".join(f"{fr['5']['f'][i]:.2f}: {fr['5']['idle'][i]:.2f}, {fr['5']['ar'][i]:.1f}" for i in range(0, 51, 5)))
    md.append(f"\nC2's july-train 1x idle {A['c2_train_idle_1x']:.3f}% -> addendum cap {A['idle_cap_1x']:.3f}%.\n")

    md.append("## Raw vault results: stuck-minutes (time-weighted idle %, tapes with stuck time)\n")
    rows = []
    for a in ROWS:
        r = [a]
        for c in CELLS:
            t = R[c[0]][c[1]]["totals"][a]
            r.append(f"{t['stuck']:.1f} ({t['idle']:.2f}%, {t['tapes_with_stuck']})")
        rows.append(r)
    md.append(table(["Arm"] + [cname(c) for c in CELLS], rows))

    md.append("\n## Static frontier S(f): stuck-minutes (idle %)\n")
    rows = []
    for i in list(range(0, 21, 2)) + list(range(25, 51, 5)):
        f = FC.STATIC_GRID[i]
        rows.append([f"{f:.2f}"] + [f"{R[c[0]][c[1]]['frontier']['stuck'][i]:.1f} ({R[c[0]][c[1]]['frontier']['idle'][i]:.2f}%)"
                                     for c in CELLS])
    md.append(table(["f"] + [cname(c) for c in CELLS], rows))

    md.append("\n## (i) PRIMARY: matched idle, Δstuck = stuck(X) - static frontier at X's idle (minutes; bank: 95% cluster CI; "
              "**bold** upper < 0, *italic* lower > 0)\n")
    rows = [[a] + [stat(a, c, "d_stuck") + ("" if R[c[0]][c[1]]["frontier_stats"][a]["inside"] else " (out of range)")
                   for c in CELLS] for a in ["A", "E", "C2"] + DYN]
    md.append(table(["Arm"] + [cname(c) for c in CELLS], rows))

    md.append("\n## (ii) Matched protection, Δidle = idle(X) - idle of the cheapest S(f) with stuck <= stuck(X) (pp)\n")
    rows = [[a] + [stat(a, c, "d_idle", 2) for c in CELLS] for a in ["A", "E", "C2"] + DYN]
    md.append(table(["Arm"] + [cname(c) for c in CELLS], rows))

    md.append("\n## (iii) At-risk (request uniform up to twice the scheduled size), ΔAR at matched idle (minutes)\n")
    rows = [[a] + [stat(a, c, "d_ar", 0) for c in CELLS] for a in ["A", "E", "C2"] + DYN]
    md.append(table(["Arm"] + [cname(c) for c in CELLS], rows))

    md.append("\n## (v) Sensitivity: Δstuck against the Pareto envelope of the static points (ex post best static)\n")
    rows = [[a] + [stat(a, c, "d_stuck_pareto") for c in CELLS] for a in DYN]
    md.append(table(["Arm"] + [cname(c) for c in CELLS], rows))

    md.append("\n## Q2 and Q3: paired differences of Δstuck (and of Δidle, pp)\n")
    pairs = [("F-CPG", "F-NOW"), ("F-ENS", "F-NOW"), ("F-ENS", "F-CPG"), ("F-ESN", "F-CPG"), ("FW-ENS", "FW-CPG"),
             ("F-CPG@C2", "F-NOW@C2"), ("F-ENS@C2", "F-NOW@C2"), ("F-ENS@C2", "F-CPG@C2")]
    rows = []
    for a, b in pairs:
        rows.append([f"{a} - {b} (Δstuck)"] + [pstat(a, b, c, "d_stuck") for c in CELLS])
        rows.append([f"{a} - {b} (Δidle)"] + [pstat(a, b, c, "d_idle", 2) for c in CELLS])
    md.append(table(["Pair"] + [cname(c) for c in CELLS], rows))

    md.append("\n## Raw paired differences against C2 and A (bank; stuck-minutes and idle pp, 95% cluster CI)\n")
    rows = []
    for a, b in [("F-ENS", "C2"), ("F-CPG", "C2"), ("F-NOW", "C2"), ("F-ENS@C2", "C2"), ("F-CPG@C2", "C2"), ("F-NOW@C2", "C2"),
                 ("C2", "A"), ("E", "A")]:
        r = [f"{a} - {b}"]
        for c in BANKC:
            cell = R[c[0]][c[1]]
            x = cell["boot"]["pairs"][f"{a}-{b}"]
            ps = cell["totals"][a]["stuck"] - cell["totals"][b]["stuck"]
            pi = cell["totals"][a]["idle"] - cell["totals"][b]["idle"]
            r.append(f"{ps:+.1f} [{x['stuck']['lo']:+.1f}, {x['stuck']['hi']:+.1f}]; {pi:+.2f} pp [{x['idle']['lo']:+.2f}, {x['idle']['hi']:+.2f}]")
        rows.append(r)
    md.append(table(["Pair"] + [cname(c) for c in BANKC], rows))

    md.append("\n## Externality: supply held below arm A in markets at u >= 0.95 (TA-hours; positive = taken from other lenders)\n")
    rows = []
    for a in ["E", "C2"] + DYN:
        r = [a]
        for c in CELLS:
            cell = R[c[0]][c[1]]
            t = cell["totals"][a]
            fs = cell["frontier_stats"][a]
            if "boot" in cell:
                b = cell["boot"]["arms"][a]
                r.append(f"{t['ext']:.1f} / {t['ext_net']:+.1f} [{b['ext_net']['lo']:+.1f}, {b['ext_net']['hi']:+.1f}] / "
                         f"{fs['d_ext_net']:+.1f} [{b['d_ext_net']['lo']:+.1f}, {b['d_ext_net']['hi']:+.1f}]")
            else:
                r.append(f"{t['ext']:.1f} / {t['ext_net']:+.1f} / {fs['d_ext_net']:+.1f}")
        rows.append(r)
    md.append("Cells: one-sided / net [CI] / net minus the static frontier's net at the arm's idle [CI].\n")
    md.append(table(["Arm"] + [cname(c) for c in CELLS], rows))

    md.append("\n## Floor behaviour (mean floor at runs; share of runs and of ticks with the floor above f_lo)\n")
    rows = []
    for a in ["F-ENS", "F-CPG", "F-NOW", "F-ESN", "F-ENS@C2", "F-CPG@C2", "F-NOW@C2"]:
        r = [a]
        for c in [x for x in CELLS if x[1] == "1"]:
            t = R[c[0]][c[1]]["totals"][a]
            r.append(f"{t['mean_floor_at_runs']:.3f}; {t['share_runs_floor_above_lo']:.2f}; {t['share_ticks_floor_above_lo']:.2f}")
        rows.append(r)
    md.append(table(["Arm"] + [c[0] for c in CELLS if c[1] == "1"], rows))
    kt = R["kelp_timing"]
    md.append(f"\nKelpDAO (L = market {kt['L']}): u_L first >= 0.99 at tick {kt['u_L_first_ge_0.99']}; "
              "first tick each floor exceeds f_lo + delta/2, and the floor at ticks 330 / 340 / 347 / 358:\n")
    rows = [[a, kt[a]["first_tick_above_mid_after_300"]] + [f"{kt[a]['floor_at'][k]:.3f}" for k in ("330", "340", "347", "358")]
            for a in ["F-ENS", "F-CPG", "F-NOW", "F-ESN", "F-ENS@C2", "F-CPG@C2", "F-NOW@C2"]]
    md.append(table(["Arm", "first tick > mid (after 300)", "330", "340", "347", "358"], rows))

    md.append("\n## Verdicts (VARIANTS.md section 5; addendum rows information only)\n")
    V = R["verdicts"]
    rows = []
    for grp in ("Q1", "Q2", "Q3", "less_idle", "info", "addendum"):
        for k, x in V[grp].items():
            rows.append([grp, k, x["verdict"], ", ".join(f"{c}: {v:+.2f}" for c, v in x["upper"].items()),
                         ", ".join(f"{c}: {v:+.2f}" for c, v in x["single_tape_points"].items())])
    md.append(table(["Question", "Arm or pair", "Verdict", "Upper 95% bounds (bank cells)", "Single-tape points"], rows))
    md.append(f"\nAnswers: {json.dumps(V['answers'])}\n")

    ph = os.path.join(HERE, "posthoc_same_config.json")
    if os.path.exists(ph):
        P = json.load(open(ph))
        md.append("\n## ADDENDUM-2 (POST HOC, information only): driver swap at a fixed configuration\n")
        md.append("cfgF = F-CPG's configuration (scope L, u_thr 0.90, f_lo 0.20, delta 0.30); cfgN = F-NOW's (scope L, "
                  "u_thr 0.85, f_lo 0.10, delta 0.40). Cells: Δstuck [CI]; Δidle pp [CI]; ΔAR [CI] (pair differences).\n")
        rows = []
        for p in ["F-CPG-F-NOW@cfgF", "F-ENS-F-NOW@cfgF", "F-CPG@cfgN-F-NOW", "F-ENS@cfgN-F-NOW", "F-CPG-F-NOW"]:
            a, b = p.split("-F-")[0], "F-" + p.split("-F-")[1]
            r = [p]
            for c in BANKC:
                cell = P[c[0]][c[1]]
                fs, x = cell["frontier_stats"], cell["boot"]["pairs"][p]
                r.append("; ".join(f"{fs[a][k] - fs[b][k]:+.{d}f} [{x[k]['lo']:+.{d}f}, {x[k]['hi']:+.{d}f}]"
                                   for k, d in (("d_stuck", 1), ("d_idle", 2), ("d_ar", 0))))
            rows.append(r)
        md.append(table(["Pair"] + [cname(c) for c in BANKC], rows))
        rows = [[a] + [f"{P[c[0]][c[1]]['totals'][a]['stuck']:.1f} ({P[c[0]][c[1]]['totals'][a]['idle']:.2f}%)" for c in CELLS]
                for a in ["F-CPG", "F-NOW@cfgF", "F-NOW", "F-CPG@cfgN", "F-ENS@cfgN"]]
        md.append("\nRaw stuck-minutes (idle %):\n")
        md.append(table(["Arm"] + [cname(c) for c in CELLS], rows))
    open(os.path.join(HERE, "tables.md"), "w").write("\n".join(md) + "\n")
    print("written", os.path.join(HERE, "tables.md"))


if __name__ == "__main__":
    main()
