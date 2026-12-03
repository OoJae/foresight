"""research/v12 shared code: paths, the analysis lock (DECLARE.md), JSON output and tape-clock helpers.

Nothing here loads a tape. The lock (`unlock`) is this package's counterpart of S0.1c's `ens_common.unlock_oos`:
- every declaration recorded in `declare_record.json` (DECLARE.md first, later addenda) must still have its recorded
  sha256;
- every script passed to `unlock` must have its current sha256 listed in one of those declarations (FV5);
- S0.1c's own lock must hold, because its loader and predictors are reused by import.
A script that analyses seen data calls `unlock()` with its own path and the v12 modules it imports, before it loads
any tape or cached forecast. Unit tests on synthetic data do not call it.

Imports never write into research/ensemble or research/floor: bytecode writing is turned off, and the S0.1c
reservoir cache is redirected to research/v12/cache (see twin.py).
"""
from __future__ import annotations

import datetime as dt
import hashlib
import json
import math
import os
import re
import sys

sys.dont_write_bytecode = True  # never write __pycache__ into the hash-locked research/ensemble or research/floor

HERE = os.path.dirname(os.path.abspath(__file__))
RESEARCH = os.path.abspath(os.path.join(HERE, ".."))
ENSEMBLE = os.path.join(RESEARCH, "ensemble")
ROOT = os.path.abspath(os.path.join(RESEARCH, ".."))
for _p in (RESEARCH, ENSEMBLE, HERE):  # HERE ends first
    if _p in sys.path:
        sys.path.remove(_p)
    sys.path.insert(0, _p)

CACHE = os.path.join(HERE, "cache")
RESULTS = os.path.join(HERE, "results")
DECLARE = os.path.join(HERE, "DECLARE.md")
DECLARE_REC = os.path.join(HERE, "declare_record.json")

SEED = 7
B_BOOT = 2000
TICK = 80
H = 8
BP = 1e4  # 1 bp of utilization = 1e-4 (2 pp = 200 bp)
MATERIAL_PP = 0.02  # FR.DELTA_Q90_WAD: a material change of the published q90
_UNLOCKED = False


def sha256(p: str) -> str:
    with open(p, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def rel(p: str) -> str:
    return os.path.relpath(os.path.abspath(p), ROOT)


_ROW = re.compile(r"^\|\s*`(research/v12/[A-Za-z0-9_./-]+\.py)`\s*\|\s*`([0-9a-f]{64})`\s*\|")


def declared_hashes(text: str) -> dict:
    """Script hash table rows of a declaration: | `research/v12/x.py` | `<sha256>` | ..."""
    out = {}
    for line in text.splitlines():
        m = _ROW.match(line.strip())
        if m:
            out[m.group(1)] = m.group(2)
    return out


def declarations() -> list[dict]:
    if not os.path.exists(DECLARE_REC):
        raise SystemExit("research/v12/declare_record.json missing: DECLARE.md was not hashed before running")
    rec = json.load(open(DECLARE_REC))
    return rec["declarations"]


def check_declarations() -> dict:
    """Every recorded declaration unchanged. Returns {script rel path: set of declared sha256}."""
    listed: dict[str, set] = {}
    for d in declarations():
        p = os.path.join(ROOT, d["file"])
        got = sha256(p)
        if got != d["sha256"]:
            raise SystemExit(f"{d['file']} sha256 {got} != recorded {d['sha256']}: the declaration is void")
        for k, v in declared_hashes(open(p).read()).items():
            listed.setdefault(k, set()).add(v)
    return listed


def unlock(*scripts: str) -> dict:
    """Allow seen data only if the declarations are unchanged and every given script is declared as it is now."""
    global _UNLOCKED
    listed = check_declarations()
    for s in scripts:
        r = rel(s)
        h = sha256(s)
        if h not in listed.get(r, set()):
            raise SystemExit(f"{r} (sha256 {h}) is not listed in any recorded declaration: declare it before running")
    import ens_common as C  # noqa: E402  (S0.1c's lock for its loader)
    C.unlock_oos()
    _UNLOCKED = True
    return {"declarations": declarations(), "scripts": {rel(s): sha256(s) for s in scripts}}


def require_unlocked():
    if not _UNLOCKED:
        raise RuntimeError("seen data is locked until v12_common.unlock() has checked DECLARE.md")


def now_utc() -> str:
    return dt.datetime.now(dt.timezone.utc).isoformat(timespec="seconds")


def utc(ts: float, fmt: str = "%H:%M:%S") -> str:
    return dt.datetime.fromtimestamp(int(ts), dt.timezone.utc).strftime(fmt)


def clean(o):
    """JSON-safe: numpy scalars and arrays to Python, NaN and inf to None."""
    import numpy as np

    if isinstance(o, dict):
        return {str(k): clean(v) for k, v in o.items()}
    if isinstance(o, (list, tuple)):
        return [clean(v) for v in o]
    if isinstance(o, np.ndarray):
        return [clean(v) for v in o.tolist()]
    if isinstance(o, (np.bool_,)):
        return bool(o)
    if isinstance(o, (np.integer,)):
        return int(o)
    if isinstance(o, (np.floating, float)):
        v = float(o)
        return None if (math.isnan(v) or math.isinf(v)) else v
    return o


def write_json(name: str, obj: dict) -> str:
    os.makedirs(RESULTS, exist_ok=True)
    p = os.path.join(RESULTS, name)
    with open(p, "w") as f:
        json.dump(clean(obj), f, indent=1)
        f.write("\n")
    return p
