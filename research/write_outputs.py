"""Write research/config.json and research/weights_float.json from research/results/main.json.

These two files are what later stages consume (gen/brain.ts, twin/, src/reactive, the lab), so every constant and
definition the twin used is spelled out here.
"""
from __future__ import annotations

import json
import math
import os

import model as Mdl

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
Q24 = 1 << 24


def q24(v: float) -> int:
    return int(round(v * Q24))


def tape_hashes() -> dict:
    out = {}
    for t in ("july-train", "july-holdout", "kelpdao"):
        p = os.path.join(ROOT, "tape", "raw", t, "manifest.json")
        if os.path.exists(p):
            m = json.load(open(p))
            out[t] = {"fromBlock": m["fromBlock"], "toBlock": m["toBlock"], "fromTime": m["fromTime"], "toTime": m["toTime"],
                      "sha256": m["sha256"]}
    p = os.path.join(ROOT, "tape", "raw", "bank-v0", "manifest.json")
    if os.path.exists(p):
        m = json.load(open(p))
        out["bank-v0"] = {"episodes": len(m["episodes"]), "manifest": "tape/raw/bank-v0/manifest.json"}
    return out


def main():
    r = json.load(open(os.path.join(HERE, "results", "main.json")))
    cfg = r["config"]
    c, s = r["scaler"]["c"], r["scaler"]["s"]
    config = {
        "version": "S0.1-v2",
        "status": "draft: frozen at PREREG commit; reservoir seed is provisional until the Lasna seed block is mined",
        "tickSeconds": 80,
        "chosenOn": "july-train (2025-07-14 00:00 .. 07-19 00:00 UTC), prequential, equal budget of 24 configs per family",
        "H": cfg["H"],
        "leakShift": cfg["leakShift"],
        "tau": Mdl.TAU,
        "head": {"eta": cfg["eta"], "etaQ24": q24(cfg["eta"]), "eps": Mdl.EPS, "clip": Mdl.WCLIP,
                 "nlmsPrediction": "raw head output w.z recomputed with the current weights on z_{T-H} (no theta)",
                 "biasFrozenAfterWarmup": True, "pooledAcrossMarkets": True,
                 "marketUpdateOrder": "manifest order (M1, M2, L)",
                 "init": "persistence: w[f1] = s1/4, bias = (c1 + 2)/4 + 0.02, all other lanes 0"},
        "lin": {"eta": cfg["lin_eta"], "etaQ24": q24(cfg["lin_eta"]), "inputs": "[f(10); 1]", "init": "persistence, as head"},
        "aci": {"gammaModel": cfg["gamma_model"], "gammaLin": cfg["gamma_lin"], "gammaCP": cfg["gamma_cp"],
                "gammaFrozen": cfg["gamma_model"], "theta0": 0.0, "clamp": [Mdl.THETA_LO, Mdl.THETA_HI],
                "rule": "theta_k += gamma * (1{y > q*} - 0.1) when the commitment matures; q* = q_raw + theta at commit",
                "gammaQ24": {"model": q24(cfg["gamma_model"]), "lin": q24(cfg["gamma_lin"]), "cp": q24(cfg["gamma_cp"])}},
        "handRule": {"a": cfg["hand"]["a"], "b": cfg["hand"]["b"], "rule": "q = max(q_CP*, u + b if u_Aave >= a)"},
        "cpBudgetMatched": cfg["cp_wide"],
        "label": {"y": "max(uHist over ticks T+1..T+H) for the commitment made at tick T",
                  "uHist": "per tick: max(u at the previous tick close, u after each exogenous event in the tick, u at this tick close)",
                  "maturity": "accepted only if T_now - T_commit == H; labels never cross a tape change"},
        "reservoir": {"N": Mdl.N_RES, "K": Mdl.K_REC, "Kin": Mdl.K_IN, "wMagnitude": Mdl.W_MAG, "winMagnitude": Mdl.WIN_MAG,
                      "biasLevels": list(Mdl.BIAS_LEVELS), "provisionalSeed": r["reservoir_seed"],
                      "derivation": "ReferenceBrain.reservoirRow: h = uint256(keccak256(abi.encode(bytes32 seed, string "
                                    "tag, uint256 r, uint256 k))); tag 'W': column = h & 31, then linear probing "
                                    "(c + 1) mod 32 to the first column not used by the row's earlier slots (4 distinct "
                                    "columns, row sum of |W| = 0.9), sign = -1 if bit 255 of h is set; tag 'Win': lane = "
                                    "h & 7 with the same probing over 8 lanes, sign from bit 255; tag 'b' with k = 0: "
                                    "bias = (-0.1, 0, +0.1)[h % 3]",
                      "derivationVersion": Mdl.RESERVOIR_VERSION,
                      "update": "x += (rtanh(W x + Win e + b) - x) >> leakShift; rtanh(p) = p(27+p^2)/(27+9p^2), +-1 for |p| >= 3",
                      "steps": "once per exogenous Morpho event (Supply, Withdraw, Borrow, Repay, Liquidate) on the market, "
                               "then once at every tick close; x resets to 0 at every tape change"},
        "eventInput": {"order": ["size", "supplyFlag", "borrowFlag", "crossFlag", "f1s", "f2s", "aaveDu", "tickFlag"],
                       "size": "+assets / prior free liquidity for Withdraw and Borrow, -assets / prior free for Supply, Repay "
                               "and Liquidate (repaid); clipped to +-4",
                       "supplyFlag": "1 for Supply or Withdraw", "borrowFlag": "1 for Borrow, Repay or Liquidate",
                       "crossFlag": "1 if an earlier log of the same transaction touched another tape market",
                       "f1s/f2s": "centred and scaled f1, f2 at the post-event utilization",
                       "aaveDu": "32 * (Aave u now - Aave u at this market's previous step), clipped to +-4",
                       "tickFlag": "1 on the tick step, 0 on event steps (the tick step has size and flags 0)",
                       "format": "int16 Q12"},
        "features": {"names": Mdl.FEATURE_NAMES, "version": Mdl.FEATURES_VERSION,
                     "definitions": {
                         "f1": "4u - 2", "f2": "-0.5 * log2(max(1 - u, 2^-16))",
                         "f3": "32 * EWMA_1/4 of per-tick du (exogenous)", "f4": "32 * EWMA_1/32 of per-tick du",
                         "f5": "16 * EWMA_1/4(sum over the tick of signed borrow flows, each over the supply just "
                               "before it), Borrow +, Repay and Liquidate repaid - (as Mirror.onMorpho)",
                         "f6": "16 * EWMA_1/4(sum over the tick of signed supply flows, each over the supply just "
                               "before it), Supply +, Withdraw - (as Mirror.onMorpho) (dagger)",
                         "f7": "32 * EWMA_1/4(sum of positive per-event du in the tick) (dagger)",
                         "f8": "max over the tick of Withdraw or Borrow assets / prior free liquidity, in [0, 4] (dagger)",
                         "f9": "32 * EWMA_1/4(per-tick du of Aave WETH), Aave u = liquidityRate / (variableBorrowRate (1 - RF))",
                         "f10": "max over other tape markets of f3 (dagger)"},
                     "ewmaUpdate": "m += alpha * (input - m), once per tick, starting from 0 at the tape start",
                     "centre": c, "scale": s,
                     "centreQ24": [q24(v) for v in c], "invScaleQ24": [q24(1 / v) for v in s],
                     "apply": "fs = clip((f - centre) / scale, -8, 8), stored as int16 Q12",
                     "fit": "centre = July mean; scale = max(std, max|f - centre| / 4); f1, f2 scales also keep u in [0, 1] within +-8",
                     "dagger": ["f6", "f7", "f8", "f10"]},
        "aave": {"u": "liquidityRate / (variableBorrowRate * (1 - RF)), RF from the reserve configuration (15% on the tapes)",
                 "labFilter": "an update is used only if it moves u by >= 0.25 pp or 300 s have passed since the last used one"},
        "eprocess": {"lanes": "j = T mod H over the evaluation kind's global tick index", "lambdaRange": [0, 0.5],
                     "ons": "lambda_{t+1} = clip(lambda_t + c z_t / A_t, 0, 1/2), z_t = d_t / (1 + lambda_t d_t), A_t = 1 + sum z^2, "
                            "c = 2 / (2 - ln 3), lambda_0 = 0",
                     "delta": "mean over markets with a matured label of rho(y, q_CP*) - rho(y, q_model), forecasts clamped to [0, 1]",
                     "threshold": 10, "restartPerKind": True},
        "decision": {"Hrule": "lexicographic on july-train: max recall at q* >= 0.99 with >= 12 min lead, then min false-alarm "
                              "hours, then min L90 ratio to CP*",
                     "eventDefinition": "uHist crosses 0.99 after >= 1 h strictly below it"},
        "weightsHash": {"definition": "keccak256(abi.encode(uint256[6] W)), W = Q8.24 lanes packed 8 per word (brain-api)",
                        "init": r["weights_hash"]["init"], "endOfWarmupProvisional": r["weights_hash"]["end_of_warmup_float_q24"]},
        "tapes": tape_hashes(),
        "source": "research/experiments.py (results/main.json)",
    }
    json.dump(config, open(os.path.join(HERE, "config.json"), "w"), indent=2)
    W = r["weights"]
    w_frz = W["w_frozen"]
    weights = {
        "description": "End-of-warm-up float64 weights after july-train, with the provisional reservoir seed, and their "
                       "Q8.24 rounding. The on-chain warm-up runs integer arithmetic, whose path differs from float by a few "
                       "LSB per step (S0.1 report 3.9), so the hash the chain must reproduce is the integer twin's "
                       "(twin/ + ReferenceBrain, S0.8) recomputed with the committed seed, not the float hash below. "
                       "'warm_fixed_point_run' is research/fixed_twin.py's integer emulation, given for comparison.",
        "reservoirSeed": r["reservoir_seed"], "H": cfg["H"], "leakShift": cfg["leakShift"],
        "layout": "w[0..31] reservoir x, w[32..41] features f1..f10, w[42] bias",
        "w_init": W["w_init"], "w_warm": w_frz, "w_warm_q24": Mdl.weights_q24(__import__("numpy").array(w_frz)),
        "w_warm_packed_hex": ["0x" + format(x, "064x") for x in Mdl.pack_lanes(Mdl.weights_q24(__import__("numpy").array(w_frz)), 32, 6)],
        "v_init": W["v_init"], "v_warm": W["v_warm"],
        "theta_after_warmup": r["theta_after_warmup"],
        "weightsHash": {"init": r["weights_hash"]["init"], "warm": r["weights_hash"]["end_of_warmup_float_q24"],
                        "warm_fixed_point_run": r["weights_hash"]["end_of_warmup_fixed"]},
    }
    json.dump(weights, open(os.path.join(HERE, "weights_float.json"), "w"), indent=1)
    print("wrote config.json and weights_float.json")


if __name__ == "__main__":
    main()
