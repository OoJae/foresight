"""Why does july-holdout H1/CP* differ (0.911 vs 0.913) when kelpdao is not loaded? Diff the two runs."""
import os, sys
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from vl_common import C, MT, champions, run_h1_stack, fmt
ch = champions()
dA = C.load(C.SETS); rA = run_h1_stack(dA, C.SETS, ch)
dB = C.load(("train", "hold", "bank")); rB = run_h1_stack(dB, ("train", "hold", "bank"), ch)
for s in ("train", "hold"):
    print(s, "cp same", all(np.array_equal(a.cp, b.cp) for a, b in zip(dA.sets[s], dB.sets[s])),
          "y same", all(np.array_equal(a.y, b.y, equal_nan=True) for a, b in zip(dA.sets[s], dB.sets[s])))
    for f in ("D0E", "D0L", "H1"):
        print(" ", s, f, "max|dq|", max(float(np.abs(a - b).max()) for a, b in zip(rA[f][s]["q"], rB[f][s]["q"])))
print("bank H1 max|dq|", max(float(np.abs(a - b).max()) for a, b in zip(rA["H1"]["bank"]["q"], rB["H1"]["bank"]["q"])))
c = dA.sets["hold"][0]
print("hold H1/CP* A", fmt(MT.ratio_ci([c], rA["H1"]["hold"]["q"], [c.cp])), "B", fmt(MT.ratio_ci([dB.sets["hold"][0]], rB["H1"]["hold"]["q"], [dB.sets["hold"][0].cp])))
