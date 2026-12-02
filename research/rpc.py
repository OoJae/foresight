"""Polite, cached, batched JSON-RPC client over several keyless public Ethereum archive endpoints.

- Every successful response is cached in a per-tape SQLite file (``tape/raw/<tape>/rpc-cache/rpc.sqlite``), keyed by
  sha256(method, params). Re-running a builder replays from disk and touches the network only for misses.
- Misses are spread over a pool of endpoints, one worker thread per endpoint, each with its own measured batch cap
  and pace. HTTP 429 or a per-item rate-limit error makes that worker back off exponentially and requeue the batch.
  A non-transient per-item error (for example "historical state not available") is retried on the other endpoints
  before it is reported.
- Endpoint limits measured on 2026-12-02 (keyless): blastapi and mevblocker take batches of 25 (~30 calls/s each),
  nodies 10, thirdweb 10, tenderly 4. publicnode refuses archive state without a token; drpc allows batches of 3.
"""
from __future__ import annotations

import hashlib
import json
import os
import queue
import sqlite3
import threading
import time
import urllib.error
import urllib.request
from typing import Any, Iterable

USER_AGENT = "foresight-research/1.0"

# (url, batch cap, min seconds between requests)
POOL = [
    ("https://eth-mainnet.public.blastapi.io", 20, 0.6),
    ("https://rpc.mevblocker.io", 20, 0.6),
    # ("https://eth-pokt.nodies.app", 10, 0.6),  # 403 for this client since 2026-12-02
    ("https://ethereum.rpc.thirdweb.com", 8, 0.8),
    ("https://mainnet.gateway.tenderly.co", 4, 0.8),
]
# eth_getLogs over wide ranges: tenderly returns up to 20k logs per call without a block-range cap.
LOGS_ENDPOINTS = ["https://mainnet.gateway.tenderly.co", "https://gateway.tenderly.co/public/mainnet"]


class RpcError(Exception):
    def __init__(self, err: Any):
        super().__init__(str(err)[:2000])
        self.err = err


class Cache:
    def __init__(self, path: str):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        self.db = sqlite3.connect(path, check_same_thread=False)
        self.db.execute("CREATE TABLE IF NOT EXISTS c (k TEXT PRIMARY KEY, v TEXT)")
        self.db.commit()

    @staticmethod
    def key(method: str, params: Any) -> str:
        return hashlib.sha256(json.dumps([method, params], sort_keys=True).encode()).hexdigest()

    def get(self, k: str):
        r = self.db.execute("SELECT v FROM c WHERE k=?", (k,)).fetchone()
        return None if r is None else json.loads(r[0])

    def put_many(self, items: list[tuple[str, Any]]):
        self.db.executemany("INSERT OR REPLACE INTO c VALUES (?,?)", [(k, json.dumps(v)) for k, v in items])
        self.db.commit()


def _post(url: str, body: Any, timeout: float = 90.0) -> Any:
    req = urllib.request.Request(
        url, data=json.dumps(body).encode(), headers={"content-type": "application/json", "user-agent": USER_AGENT}
    )
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read())


def _is_transient(err: Any) -> bool:
    s = json.dumps(err).lower()
    return any(
        w in s
        for w in ("rate", "limit exceeded", "too many", "timeout", "temporarily", "429", "busy", "unavailable",
                  "capacity", "try again")
    )


class Rpc:
    def __init__(self, cache_path: str, pool: list[tuple[str, int, float]] | None = None, verbose: bool = False):
        self.cache = Cache(cache_path)
        self.pool = pool or POOL
        self.n_http = 0
        self.n_hits = 0
        self.verbose = verbose
        self._lock = threading.Lock()

    # -- pooled batch execution --------------------------------------------------------------------------------------
    def _run_pool(self, calls: list[tuple[str, Any]]) -> list[dict]:
        """Execute calls over the endpoint pool; returns {'result'} or {'error'} per call (after all retries)."""
        if not calls:
            return []
        out: list[dict | None] = [None] * len(calls)
        tried: list[set] = [set() for _ in calls]
        todo: queue.Queue = queue.Queue()
        for i in range(len(calls)):
            todo.put(i)
        remaining = [len(calls)]
        done_ev = threading.Event()

        def finish(i: int, val: dict):
            with self._lock:
                if out[i] is None:
                    out[i] = val
                    remaining[0] -= 1
                    if remaining[0] == 0:
                        done_ev.set()

        def worker(url: str, cap: int, gap: float):
            backoff = 0
            last = 0.0
            while not done_ev.is_set():
                idx: list[int] = []
                try:
                    while len(idx) < cap:
                        i = todo.get(timeout=0.2)
                        if url in tried[i] and len(tried[i]) < len(self.pool):
                            todo.put(i)  # leave it for an endpoint that has not failed it yet
                            time.sleep(0.02)
                            break
                        idx.append(i)
                except queue.Empty:
                    pass
                if not idx:
                    continue
                wait = gap - (time.time() - last)
                if wait > 0:
                    time.sleep(wait)
                body = [{"jsonrpc": "2.0", "id": k, "method": calls[i][0], "params": calls[i][1]} for k, i in enumerate(idx)]
                last = time.time()
                with self._lock:
                    self.n_http += 1
                try:
                    res = _post(url, body)
                    if isinstance(res, dict):
                        raise RpcError(res.get("error", res))
                    by_id = {o.get("id"): o for o in res}
                    limited = False
                    for k, i in enumerate(idx):
                        o = by_id.get(k)
                        if o is not None and o.get("result") is not None:
                            finish(i, {"result": o["result"]})
                        elif o is None or _is_transient(o.get("error")):
                            limited = True
                            todo.put(i)
                        else:
                            tried[i].add(url)
                            if len(tried[i]) >= len(self.pool):
                                finish(i, {"error": o.get("error")})
                            else:
                                todo.put(i)
                    backoff = backoff + 1 if limited else 0
                except Exception as e:  # noqa: BLE001
                    for i in idx:
                        todo.put(i)
                    backoff += 1
                    if self.verbose:
                        print(f"  [{url}] {type(e).__name__}: {str(e)[:120]}", flush=True)
                if backoff:
                    time.sleep(min(60.0, 1.5 * 2 ** min(backoff, 6)))

        threads = [threading.Thread(target=worker, args=p, daemon=True) for p in self.pool]
        for t in threads:
            t.start()
        done_ev.wait()
        return out  # type: ignore[return-value]

    # -- public API --------------------------------------------------------------------------------------------------
    def call_many(self, calls: list[tuple[str, Any]], allow_error: bool = False, chunk: int = 400) -> list[Any]:
        """Batched calls with caching. Errors raise unless allow_error (then {'error'} objects are returned)."""
        keys = [Cache.key(m, p) for m, p in calls]
        out: list[Any] = [None] * len(calls)
        miss = []
        for i, k in enumerate(keys):
            v = self.cache.get(k)
            if v is None:
                miss.append(i)
            else:
                out[i] = v
                self.n_hits += 1
        for s in range(0, len(miss), chunk):
            idx = miss[s : s + chunk]
            t0 = time.time()
            res = self._run_pool([calls[i] for i in idx])
            put = []
            for i, r in zip(idx, res):
                out[i] = r
                if "result" in r:
                    put.append((keys[i], r))
            if put:
                self.cache.put_many(put)
            if self.verbose:
                print(f"  rpc: {s + len(idx)}/{len(miss)} misses ({len(idx) / max(1e-9, time.time() - t0):.1f}/s)", flush=True)
        if not allow_error:
            for i, o in enumerate(out):
                if "error" in o:
                    raise RpcError({"call": calls[i], "error": o["error"]})
            return [o["result"] for o in out]
        return out

    def call(self, method: str, params: Any) -> Any:
        return self.call_many([(method, params)])[0]

    def _logs_once(self, params: list) -> dict:
        k = Cache.key("eth_getLogs", params)
        v = self.cache.get(k)
        if v is not None:
            self.n_hits += 1
            return v
        last: Any = None
        for attempt in range(8):
            for url in LOGS_ENDPOINTS:
                try:
                    with self._lock:
                        self.n_http += 1
                    res = _post(url, {"jsonrpc": "2.0", "id": 1, "method": "eth_getLogs", "params": params}, timeout=180)
                    if "result" in res:
                        val = {"result": res["result"]}
                        self.cache.put_many([(k, val)])
                        return val
                    last = res.get("error")
                    if not _is_transient(last):
                        return {"error": last}
                except urllib.error.HTTPError as e:
                    last = f"HTTP {e.code}"
                    if e.code in (400, 413):
                        return {"error": last}
                except Exception as e:  # noqa: BLE001
                    last = repr(e)
                time.sleep(1.0)
            time.sleep(min(60, 2.0 * 2**attempt))
        return {"error": last}

    def get_logs(self, address: str | list[str], topics: list, frm: int, to: int, step: int = 5000) -> list[dict]:
        """eth_getLogs over [frm, to] in chunks, shrinking the chunk on errors ('too many results')."""
        logs: list[dict] = []
        b = frm
        cur = step
        while b <= to:
            e = min(to, b + cur - 1)
            r = self._logs_once([{"address": address, "topics": topics, "fromBlock": hex(b), "toBlock": hex(e)}])
            if "error" in r:
                if cur <= 1:
                    raise RpcError(r["error"])
                cur = max(1, cur // 4)
                continue
            logs.extend(r["result"])
            b = e + 1
            if len(r["result"]) < 5000 and cur < step:
                cur = min(step, cur * 2)
        return logs


def chunks(xs: list, n: int) -> Iterable[list]:
    for i in range(0, len(xs), n):
        yield xs[i : i + n]
