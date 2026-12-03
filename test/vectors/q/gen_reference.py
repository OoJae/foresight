#!/usr/bin/env python3
"""Reference vectors for Q.expNegQ24 (docs/spec-v1.2.md 3.4), written to test/vectors/q/expneg.json.

Python standard library only (decimal, json, random); no third-party package.

For each point x (uint256, Q24) the file holds:
- `want`: the spec's integer algorithm, transcribed with Python integers. The chain must equal it bit for bit;
- `ref`: e^{-x / 2^24} * 2^24, the true value, computed with 60-digit decimal arithmetic and printed with
  50 significant digits;
- `refE18`: round(ref * 10^18), the reference as an integer that Solidity can compare: |want * 10^18 - refE18| <=
  10^18 is "within 1 Q24 ulp".

The points: 0..63, every k boundary (k LN2 - 2 .. k LN2 + 2 for k = 0..24), the cutoff 17 * 2^24 +- 3, a few very
large inputs, then fixed-seed random points (uniform over [0, 18 * 2^24) and log-uniform over [1, 2^31]) up to 10,000
distinct points.

    python3 test/vectors/q/gen_reference.py           # writes the file
    python3 test/vectors/q/gen_reference.py --check   # exits 1 if the file differs from what this script writes
"""
from __future__ import annotations

import json
import random
import sys
from decimal import ROUND_HALF_EVEN, Context, Decimal, localcontext
from pathlib import Path

LN2_Q24 = 11_629_080  # round(ln 2 * 2^24)
CUTOFF = 17 << 24
N_POINTS = 10_000
SEED = 20261203
OUT = Path(__file__).with_name("expneg.json")


def expneg_spec(x: int) -> int:
    """Q.expNegQ24, spec-v1.2 3.4, in Python integers."""
    if x >= CUTOFF:
        return 0
    k = x // LN2_Q24
    r = (x - k * LN2_Q24) << 24  # Q48
    one = 1 << 48
    t = one
    for n in range(10, 0, -1):
        t = one - ((r * t) >> 48) // n
    s = 24 + k
    q = t >> s
    rem = t - (q << s)
    half = 1 << (s - 1)
    if rem > half or (rem == half and q & 1):
        q += 1
    return q


def reference(x: int) -> Decimal:
    """e^{-x / 2^24} * 2^24 with 60 significant digits."""
    with localcontext(Context(prec=60, Emin=-999_999_999, Emax=999_999_999)):
        return (Decimal(-x) / Decimal(1 << 24)).exp() * Decimal(1 << 24)


def fifty(v: Decimal) -> str:
    """v with 50 significant digits."""
    if v == 0:
        return "0"
    with localcontext(Context(prec=50)):
        return format(+v, "E") if v.adjusted() < -6 else format(+v, "f")


def points() -> list[int]:
    seen: set[int] = set()
    out: list[int] = []

    def add(x: int) -> None:
        if 0 <= x < 1 << 256 and x not in seen:
            seen.add(x)
            out.append(x)

    for x in range(64):
        add(x)
    for k in range(25):
        for d in range(-2, 3):
            add(k * LN2_Q24 + d)
    for d in range(-3, 4):
        add(CUTOFF + d)
    for x in ((1 << 31) - 1, 1 << 31, (1 << 32) - 1, 1 << 40, (1 << 64) - 1, 1 << 128, 1 << 255, (1 << 256) - 1):
        add(x)
    rng = random.Random(SEED)
    while len(out) < N_POINTS:
        if rng.random() < 0.6:
            add(rng.randrange(18 << 24))
        else:
            add(int(2 ** (rng.random() * 31)))
    return out


def build() -> str:
    xs = points()
    want, ref, ref_e18 = [], [], []
    for x in xs:
        w = expneg_spec(x)
        r = reference(x)
        want.append(str(w))
        ref.append(fifty(r))
        with localcontext(Context(prec=80)):
            ref_e18.append(str(int((r * Decimal(10) ** 18).to_integral_value(rounding=ROUND_HALF_EVEN))))
        # The generator's own guard: the algorithm is within 1 ulp of the truth.
        with localcontext(Context(prec=80)):
            assert abs(Decimal(w) - r) <= 1, (x, w, r)
    doc = {
        "description": "Q.expNegQ24 (spec-v1.2 3.4): want = the integer algorithm; ref = e^{-x/2^24} * 2^24 "
        "(60-digit decimal, 50 significant digits shown); refE18 = round(ref * 1e18)",
        "generator": "test/vectors/q/gen_reference.py (Python stdlib decimal)",
        "ln2Q24": LN2_Q24,
        "cutoffQ24": CUTOFF,
        "seed": SEED,
        "n": len(xs),
        "x": [str(x) for x in xs],
        "want": want,
        "refE18": ref_e18,
        "ref": ref,
    }
    return json.dumps(doc, indent=0) + "\n"


def main() -> int:
    text = build()
    if "--check" in sys.argv[1:]:
        if not OUT.exists() or OUT.read_text() != text:
            print(f"{OUT} is out of date: run python3 test/vectors/q/gen_reference.py", file=sys.stderr)
            return 1
        print(f"{OUT}: up to date ({N_POINTS} points)")
        return 0
    OUT.write_text(text)
    print(f"wrote {OUT} ({N_POINTS} points)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
