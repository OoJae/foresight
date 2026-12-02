"""Ethereum mainnet constants, ABI helpers and block-at-timestamp resolution for the Foresight tapes."""
from __future__ import annotations

import bisect
from typing import Iterable

MORPHO = "0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb"
AAVE_POOL = "0x87870Bca3F3fD6335C3F4ce8392D69350B4fA4E2"
WETH = "0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2"
MULTICALL3 = "0xcA11bde05977b3631167028862bE2a173976CA11"
MORPHO_DEPLOY_BLOCK = 18883124

T_SUPPLY = "0xedf8870433c83823eb071d3df1caa8d008f12f6440918c20d75a3602cda30fe0"
T_WITHDRAW = "0xa56fc0ad5702ec05ce63666221f796fb62437c32db1aa1aa075fc6484cf58fbf"
T_BORROW = "0x570954540bed6b1304a87dfe815a5eda4a648f7097a16240dcd85c9b5fd42a43"
T_REPAY = "0x52acb05cebbd3cd39715469f22afbf5a17496295ef3bc9bb5944056c63ccaa09"
T_ACCRUE = "0x9d9bd501d0657d7dfe415f779a620a62b78bc508ddc0891fbbd8b7ac0f8fce87"
T_LIQUIDATE = "0xa4946ede45d0c6f06a0f5ce92c9ad3b4751452d2fe0e25010783bcab57a67e41"
T_CREATE_MARKET = "0xac4b2400f169220b0c0afdde7a0b32e775ba727ea1cb30b35f935cdaab8683ac"
T_RDU = "0x804c9b842b2748a22bb64b345453a3de7ca54a6ca45ce00d415894979e22897a"  # Aave ReserveDataUpdated
MORPHO_TOPICS = [T_SUPPLY, T_WITHDRAW, T_BORROW, T_REPAY, T_ACCRUE, T_LIQUIDATE]

# The three tape markets (ids verified against idToMarketParams in build_tapes.py).
MARKETS = {
    "L": "0xd0e50cdac92fe2172043f5e0c36532c6369d24947e40968f34a5e8819ca9ec5d",  # wstETH/WETH-94.5
    "M1": "0xb8fc70e82bc5bb53e773626fcc6a23f7eefa036918d7ef216ecfb1950a94a85e",  # wstETH/WETH-96.5
    "M2": "0x37e7484d642d90f14451f1910ba4b7b8e4c3ccdd0ec28f8b2bdb35479e472ba7",  # weETH/WETH-94.5
}

SEL_MARKET = "0x5c60e39a"  # market(bytes32)
SEL_ID_TO_PARAMS = "0x2c3c9157"  # idToMarketParams(bytes32)
SEL_AAVE_RESERVE_DATA = "0x35ea6a75"  # getReserveData(address)
SEL_MC_TS = "0x0f28c97d"  # Multicall3.getCurrentBlockTimestamp()
SEL_MC_AGG3 = "0x82ad56cb"  # Multicall3.aggregate3((address,bool,bytes)[])
RAY = 10**27


def pad32(h: str) -> str:
    return h.lower().replace("0x", "").rjust(64, "0")


def topic_addr(a: str) -> str:
    return "0x" + pad32(a)


def words(data: str) -> list[int]:
    d = data[2:] if data.startswith("0x") else data
    return [int(d[i : i + 64], 16) for i in range(0, len(d), 64)]


def enc_aggregate3(calls: list[tuple[str, str]]) -> str:
    """ABI-encode Multicall3.aggregate3 for (target, calldata) pairs, allowFailure = true."""
    n = len(calls)
    head = [pad32(hex(0x20)), pad32(hex(n))]
    tails: list[str] = []
    offs: list[int] = []
    off = 32 * n
    for target, cd in calls:
        b = cd[2:]
        blen = len(b) // 2
        padded = b + "0" * ((64 - len(b) % 64) % 64)
        t = pad32(target) + pad32("0x1") + pad32(hex(0x60)) + pad32(hex(blen)) + padded
        offs.append(off)
        tails.append(t)
        off += len(t) // 2
    return SEL_MC_AGG3 + "".join(head) + "".join(pad32(hex(o)) for o in offs) + "".join(tails)


def dec_aggregate3(ret: str) -> list[tuple[bool, str]]:
    d = ret[2:]
    w = lambda i: int(d[64 * i : 64 * i + 64], 16)  # noqa: E731
    base = w(0) // 32  # offset of array in words
    n = w(base)
    out = []
    for k in range(n):
        toff = w(base + 1 + k) // 32 + base + 1
        ok = w(toff) != 0
        boff = w(toff + 1) // 32 + toff
        blen = w(boff)
        out.append((ok, "0x" + d[64 * (boff + 1) : 64 * (boff + 1) + 2 * blen]))
    return out


def dec_market(ret: str) -> dict:
    w = words(ret)
    return {"tsa": w[0], "tss": w[1], "tba": w[2], "tbs": w[3], "lastUpdate": w[4], "fee": w[5]}


def dec_aave_reserve(ret: str) -> dict:
    """Aave v3 getReserveData (ReserveDataLegacy). Returns rates in ray and the reserve factor in bps."""
    w = words(ret)
    cfg = w[0]
    return {
        "configuration": cfg,
        "reserveFactorBps": (cfg >> 64) & 0xFFFF,
        "liquidityIndex": w[1],
        "liquidityRate": w[2],
        "variableBorrowIndex": w[3],
        "variableBorrowRate": w[4],
        "lastUpdateTimestamp": w[6],
    }


def aave_u(liquidity_rate: int, variable_borrow_rate: int, rf_bps: int) -> float:
    """u = liquidityRate / (variableBorrowRate * (1 - RF)), the spec's rate-implied supply usage ratio."""
    if variable_borrow_rate == 0:
        return 0.0
    return liquidity_rate / (variable_borrow_rate * (1 - rf_bps / 10000))


class BlockClock:
    """Resolves 'last block with timestamp <= T' using known (block, ts) anchors plus Multicall3 timestamp probes."""

    def __init__(self, rpc):
        self.rpc = rpc
        self.known: dict[int, int] = {}

    def add(self, pairs: Iterable[tuple[int, int]]):
        for b, t in pairs:
            self.known[b] = t

    def fetch_ts(self, blocks: list[int]):
        need = sorted({b for b in blocks if b not in self.known})
        if not need:
            return
        calls = [("eth_call", [{"to": MULTICALL3, "data": SEL_MC_TS}, hex(b)]) for b in need]
        res = self.rpc.call_many(calls)
        for b, r in zip(need, res):
            self.known[b] = int(r, 16)

    def resolve(self, targets: list[int], lo_block: int, hi_block: int) -> list[int]:
        """For each target time T, the largest block b in [lo, hi] with ts(b) <= T.

        Post-merge, consecutive blocks are 12 s apart unless slots were missed. Between two known anchors
        (b1, t1), (b2, t2) with (t2 - t1) / 12 == b2 - b1 no slot was missed, so every block in between is known
        exactly; only intervals with a missed slot are probed.
        """
        self.fetch_ts([lo_block, hi_block])
        out: dict[int, int] = {}
        for _round in range(40):
            ks = sorted(self.known)
            tss = [self.known[k] for k in ks]
            probe: set[int] = set()
            for T in targets:
                if T in out:
                    continue
                i = bisect.bisect_right(tss, T) - 1
                if i < 0:
                    raise RuntimeError(f"target {T} precedes lo_block {lo_block}")
                b1, t1 = ks[i], tss[i]
                if i == len(ks) - 1:
                    g = b1 + (T - t1) // 12
                    if g == b1:
                        out[T] = b1
                    else:
                        probe |= {g, g + 1}
                    continue
                b2, t2 = ks[i + 1], tss[i + 1]
                if b2 == b1 + 1:
                    out[T] = b1
                    continue
                if (t2 - t1) // 12 == b2 - b1:
                    out[T] = b1 + (T - t1) // 12
                    continue
                # A slot was missed in (b1, b2). g = b1 + (T - t1) // 12 is an upper bound on the answer, and if
                # ts(g) <= T then g is the answer (ts(g + 1) >= t1 + 12 (g + 1 - b1) > T). Otherwise g becomes a new
                # anchor that splits the interval, and the next round continues from there.
                g = min(b2 - 1, b1 + (T - t1) // 12)
                probe.add(g)
                if b2 - b1 > 64:
                    probe.add((b1 + b2) // 2)
            if not probe:
                break
            self.fetch_ts(sorted(probe))
        missing = [T for T in targets if T not in out]
        if missing:
            raise RuntimeError(f"unresolved boundaries: {missing[:5]}")
        return [out[T] for T in targets]
