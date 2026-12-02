"""Bank 'fresh' labels only (no replayed market-hours), scored with S0.1's own bootstrap (market strata, 64-tick blocks)."""
import os, pickle, sys
import numpy as np
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.abspath(os.path.join(HERE, "..")))
sys.path.insert(0, HERE)
import common as C  # noqa: E402
from v3_ci_dependence import fresh_mask  # noqa: E402
E = C.E
fc = pickle.load(open(os.path.join(HERE, "cache", "fc.pkl"), "rb"))
fm = fresh_mask(fc["t"]["bank"], fc["ids"]["bank"])
ys = [np.where(m > 0, y, np.nan) for y, m in zip(fc["y"]["bank"], fm)]
class TF:  # minimal stand-in with ids, as unit_losses needs
    def __init__(self, ids): self.ids = ids
tfs = [TF(i) for i in fc["ids"]["bank"]]
for a, b in (("H1", "cp"), ("H1", "cpw"), ("cpw", "cp")):
    r = E.boot_ratio(E.unit_losses(tfs, ys, fc[a]["bank"], fc[b]["bank"]))
    print(f"bank fresh-only, S0.1 bootstrap: {a}/{b} {r['ratio']:.4f} [{r['lo']:.4f}, {r['hi']:.4f}] units {r['units']}")
