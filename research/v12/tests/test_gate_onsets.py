"""gate_onsets.py on synthetic data: intervals, onset ticks, window coverage and the i.i.d. calibrated stream."""
import os
import sys
import unittest
from types import SimpleNamespace as NS

import numpy as np

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))
import gate_onsets as G  # noqa: E402
import v12_common as VC  # noqa: E402,F401
import evidence as EV  # noqa: E402


def synth_stream(K=4000, M=3, seed=4, miss=0.1):
    rng = np.random.default_rng(seed)
    y = rng.random((K, M))
    q = np.full((K, M), 1 - miss)
    ctx = NS(y=y, u=np.zeros((K, M)))
    return EV.build_stream([ctx], {"q": [q], "r": [np.full((K, M), 0.5)]})


class Helpers(unittest.TestCase):
    def test_intervals(self):
        self.assertEqual(G.intervals([0, 1, 1, 0, 1]), [[1, 3], [4, 5]])
        self.assertEqual(G.intervals([1, 1]), [[0, 2]])
        self.assertEqual(G.intervals([0, 0]), [])

    def test_onset_tick(self):
        t = np.arange(10) * 80.0
        self.assertEqual(G.onset_tick(t, 160.0), 2)
        self.assertEqual(G.onset_tick(t, 161.0), 3)
        self.assertEqual(G.onset_tick(t, 1e9), 10)

    def test_window_coverage(self):
        st = synth_stream()
        w = G.window_coverage(st, "q")
        n = np.cumsum(st.counts())
        self.assertTrue(np.all(np.isnan(w[n < 512])))
        self.assertTrue(np.all(~np.isnan(w[n >= 512])))
        self.assertTrue(np.nanmax(w) <= 1 and np.nanmin(w) >= 0)

    def test_dispersion_iid_near_binomial(self):
        st = synth_stream(K=20000)
        d = G.dispersion(st, "q")
        self.assertAlmostEqual(d["pooled_cov"], 0.9, delta=0.01)
        self.assertGreater(d["variance_ratio"], 0.6)
        self.assertLess(d["variance_ratio"], 1.6)

    def test_synthetic_calibrated_mostly_open(self):
        st = synth_stream(K=6000)
        r = G.synthetic(st, EV, seed=3, reps=2)
        self.assertGreater(r["open_share_mean"], 0.8)
        self.assertEqual(len(r["replicates"]), 2)

    def test_interval_rows_utc(self):
        t = 1_700_000_000 + np.arange(6) * 80.0
        rows = G.interval_rows(np.array([0, 1, 1, 0, 0, 1], bool), t)
        self.assertEqual(rows[0]["ticks"], [1, 3])
        self.assertEqual(rows[1]["utc"][1], "end")


if __name__ == "__main__":
    unittest.main()
