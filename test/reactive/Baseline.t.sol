// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";
import { ReallocationReactive } from "@team/ReallocationReactive.sol";

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { ForesightTypes as T } from "../../src/interfaces/IForecastStore.sol";
import { ForesightDefaults } from "../../src/reactive/ForesightDefaults.sol";
import { FR, Pub } from "../../src/reactive/lib/FRStorage.sol";
import { FRTestBase } from "./helpers/FRTestBase.sol";

/// @notice FR-BASE gate parity (spec-v1.2 4.1, 6, D12; pitch K3b): BASELINE runs the same gate as MODEL, starts CLOSED,
/// opens by the same rule, never becomes EARNED (its published predictor is CP1, so the e-process denominator is 0), and
/// a CLOSED MODEL or BASELINE instance never pokes.
contract BaselineTest is FRTestBase {
    uint8 internal constant H = 8;
    bytes32 internal constant TIER_CHANGED = keccak256("TierChanged(uint8,uint8,uint8,uint64,uint64,int64)");
    bytes32 internal constant COMMITTED = keccak256("Committed(uint64,uint256[])");
    bytes32 internal constant SCORED = keccak256("Scored(uint64,uint8,uint8,uint64,uint256,bool)");
    bytes32 internal constant RR_POKED = keccak256("RRPoked(uint64)");
    bytes32 internal constant RR_POKE_SKIPPED = keccak256("RRPokeSkipped(uint64,uint8)");

    /// D12: the Aave hand rule is disabled in v1.2 (handA = 2.0, never reached), so D's predictor is CPg.
    function _baseline(bool split) internal {
        _deploy(FR.MODE_BASELINE, H, split);
        I.ModelParams memory mp = ForesightDefaults.model();
        mp.H = H;
        mp.handAQ24 = 33_554_432;
        mp.handBQ24 = 0;
        fr.setModelParams(mp);
    }

    function _permissive() internal pure returns (I.TierParams memory tp) {
        tp = ForesightDefaults.tiers();
        tp.minLabelsPerH = 0;
        tp.lossMinQ24 = 0;
        tp.covOpenLoQ24 = 0;
        tp.covCloseLoQ24 = 0;
        tp.covOpenHiQ24 = uint32(1 << 24);
        tp.covCloseHiQ24 = uint32(1 << 24);
    }

    function _ackInFlight() internal {
        Pub memory p = _pub();
        if (p.inFlight != 0) _ack(uint64(p.inFlight), FR.ACK_STORED);
    }

    /// One tick of `fr` (split: A, B and C) with its logs.
    function _step(bool split) internal returns (Vm.Log[] memory logs) {
        if (!split) {
            vm.recordLogs();
            _tick();
            return vm.getRecordedLogs();
        }
        vm.recordLogs();
        _tick();
        Vm.Log[] memory a = vm.getRecordedLogs();
        uint64 t = nextTick - 1;
        (, Vm.Log[] memory b) = _hopBLogs(t);
        if (_learnDue(t)) _hopC(t);
        logs = new Vm.Log[](a.length + b.length);
        for (uint256 i; i < a.length; ++i) {
            logs[i] = a[i];
        }
        for (uint256 i; i < b.length; ++i) {
            logs[a.length + i] = b[i];
        }
    }

    /* ------------------------------------------------------------------------------------------------------------ */

    /// FR-BASE starts CLOSED (NO_EVIDENCE) and publishes only the CLOSED status: gateOpen = 0, never PREPOSITION, never
    /// material (v1.1 published BASELINE as EARNED from tick 1).
    function test_frBase_startsClosed() public {
        _baseline(false);
        _tick();
        uint256 statuses;
        for (uint256 i; i < 70; ++i) {
            _randomFlows(i, 3);
            Vm.Log[] memory logs = _step(false);
            Req[] memory rs = _requests(logs, address(fr));
            for (uint256 k; k < rs.length; ++k) {
                assertEq(rs[k].flags, uint8(1 << T.KIND_SHIFT), "gate closed, no PREPOSITION");
                assertEq(rs[k].trigger & (FR.P_DELTA | FR.P_TIER | FR.P_WIND | FR.P_HEARTBEAT), 0, "status only");
                ++statuses;
            }
            assertEq(_pub().pending & FR.P_MATERIAL, 0, "never material");
            _ackInFlight();
        }
        assertEq(statuses, 3, "ticks 1, 31, 61");
        I.TierView memory tv = fr.tier();
        assertEq(tv.tier, FR.TIER_CLOSED);
        assertEq(tv.reason, FR.R_NO_EVIDENCE);
    }

    /// FR-BASE opens by the same rule as FR-LAB: with the same TierParams and the same labels per tick, BASELINE and
    /// MODEL reach CALIBRATED on the same tick (8 complete blocks), with reason OK and a tier-change publish with the
    /// gate open. A coverage band that excludes BASELINE's window coverage keeps it CLOSED as MISCALIBRATED.
    function test_frBase_opensBySameRule() public {
        uint256[2] memory openedAt;
        for (uint256 mode; mode < 2; ++mode) {
            if (mode == 0) _deploy(FR.MODE_MODEL, H, false);
            else _baseline(false);
            fr.setTierParams(_permissive());
            _tick();
            Vm.Log[] memory logs;
            for (uint256 i; i < 300 && fr.tier().tier == FR.TIER_CLOSED; ++i) {
                _ackInFlight();
                logs = _step(false);
            }
            assertEq(fr.tier().tier, FR.TIER_CALIBRATED, mode == 0 ? "MODEL opened" : "BASELINE opened");
            assertEq(fr.tier().reason, FR.R_OK);
            assertEq(fr.scores().blocksDone, 8, "on the tick the 8th block completed");
            assertEq(_countOf(logs, address(fr), TIER_CHANGED), 1);
            Req[] memory rs = _requests(logs, address(fr));
            assertEq(rs.length, 1, "the tier change published in the same tick");
            assertEq(rs[0].flags & T.FLAG_GATE_OPEN, T.FLAG_GATE_OPEN);
            assertEq(rs[0].flags & T.FLAG_PREPOSITION, 0);
            assertTrue(rs[0].trigger & FR.P_TIER != 0);
            openedAt[mode] = _core().lastTick;
        }
        assertEq(openedAt[1], openedAt[0], "the same tick for MODEL and BASELINE");

        // A band BASELINE's coverage cannot meet: CLOSED, MISCALIBRATED.
        _baseline(false);
        I.TierParams memory tp = _permissive();
        tp.covOpenLoQ24 = uint32(1 << 24);
        tp.covOpenHiQ24 = uint32(1 << 24);
        tp.covCloseHiQ24 = uint32(1 << 24);
        fr.setTierParams(tp);
        _tick();
        for (uint256 i; i < openedAt[0] + 2; ++i) {
            _randomFlows(i, 3);
            _ackInFlight();
            _step(false);
        }
        assertGe(fr.scores().blocksDone, 8);
        assertLt(fr.tier().coverageQ24, uint64(1 << 24), "not every label covered");
        assertEq(fr.tier().tier, FR.TIER_CLOSED);
        assertEq(fr.tier().reason, FR.R_MISCALIBRATED);
    }

    /// FR-BASE never becomes EARNED: its published lane is CP1 (lane 192 = lane 208 with the hand rule off), so every
    /// scaled-Delta bet has den = 0 and is not made; the e-process lanes stay at E = 1, even with eOpen at one ulp.
    function test_frBase_neverEarned_denZero() public {
        _baseline(true);
        I.TierParams memory tp = _permissive();
        tp.eOpenQ24 = 1; // any winning bet would open EARNED
        tp.eCloseQ24 = 0;
        fr.setTierParams(tp);
        _tick();
        bool opened;
        for (uint256 i; i < 260; ++i) {
            _randomFlows(i, 3);
            _ackInFlight();
            Vm.Log[] memory logs = _step(true);
            for (uint256 k; k < logs.length; ++k) {
                if (logs[k].emitter != address(fr)) continue;
                if (logs[k].topics[0] == COMMITTED) {
                    uint256[] memory w = abi.decode(logs[k].data, (uint256[]));
                    for (uint256 m; m < w.length; ++m) {
                        assertEq((w[m] >> FR.LANE_PUB) & 0xffff, (w[m] >> FR.LANE_CP1) & 0xffff, "q_pub = q_CP1");
                    }
                } else if (logs[k].topics[0] == TIER_CHANGED) {
                    (, uint8 to,,,,) = abi.decode(logs[k].data, (uint8, uint8, uint8, uint64, uint64, int64));
                    assertTrue(to != FR.TIER_EARNED, "never EARNED");
                    if (to == FR.TIER_CALIBRATED) opened = true;
                }
            }
            Req[] memory rs = _requests(logs, address(fr));
            for (uint256 k; k < rs.length; ++k) {
                assertEq(rs[k].flags & T.FLAG_PREPOSITION, 0, "never PREPOSITION");
            }
        }
        assertTrue(opened, "D's gate opened (CALIBRATED)");
        assertEq(fr.tier().tier, FR.TIER_CALIBRATED);
        I.ScoreView memory sv = fr.scores();
        assertGt(sv.nLabels, 600);
        for (uint256 j; j < 16; ++j) {
            assertEq(sv.logEQ24[j], 0, "no bet: E = 1 on every lane");
        }
        assertEq(sv.minLogEQ24, 0);
        assertEq(sv.lossPubWad, sv.lossRefWad, "the published predictor is the reference");
    }

    /// pitch K3b: a CLOSED MODEL or BASELINE instance never pokes. Both run CLOSED (default gate, before the evidence
    /// floor) under flows that move q*_pub by >= 2 pp, with an owned RR and every publish acked Stored: no material
    /// publish, no poke attempt (neither RRPoked nor RRPokeSkipped). The same flows on TRIGGER do poke (control).
    function test_noPokeWhileClosed_modelAndBaseline() public {
        for (uint256 mode; mode < 3; ++mode) {
            if (mode == 0) _deploy(FR.MODE_MODEL, H, true);
            else if (mode == 1) _baseline(false);
            else _deploy(FR.MODE_TRIGGER, H, false);
            bool split = mode == 0;
            ReallocationReactive rr = _wireRR();
            _tick();
            uint256 pokes;
            uint256 skips;
            uint256 bigMoves;
            uint256 lastQ;
            for (uint256 i; i < 90; ++i) {
                // Move a market by several pp every tick (borrow, then repay, a quarter of its free liquidity).
                uint256 m = i % 3;
                uint256 a = (tsa[m] - tba[m]) / 4;
                if (i % 2 == 0) _borrow(m, a);
                else _repay(m, a);
                Vm.Log[] memory logs = _step(split);
                for (uint256 k; k < logs.length; ++k) {
                    if (logs[k].emitter == address(fr) && logs[k].topics[0] == COMMITTED) {
                        uint256 q = (abi.decode(logs[k].data, (uint256[]))[m] >> FR.LANE_PUB) & 0xffff;
                        if ((q > lastQ ? q - lastQ : lastQ - q) * FR.WAD_PER_Q15 >= FR.DELTA_Q90_WAD) ++bigMoves;
                        lastQ = q;
                    }
                }
                vm.recordLogs();
                _ackInFlight();
                Vm.Log[] memory ackLogs = vm.getRecordedLogs();
                pokes += _countOf(ackLogs, address(fr), RR_POKED);
                skips += _countOf(ackLogs, address(fr), RR_POKE_SKIPPED);
                _rrSettle(rr);
                if (mode < 2) assertEq(fr.tier().tier, FR.TIER_CLOSED, "CLOSED throughout");
            }
            assertGt(bigMoves, 20, "the flows moved q_pub by >= 2 pp");
            if (mode < 2) {
                assertEq(pokes, 0, mode == 0 ? "MODEL CLOSED never pokes" : "BASELINE CLOSED never pokes");
                assertEq(skips, 0, "no poke is even attempted");
            } else {
                assertGt(pokes, 0, "control: TRIGGER pokes on the same flows");
            }
        }
    }

    /// D43 in BASELINE (FR-BASE): a market locked at u = 1 with theta_CP1 = +0.05. The published lane 192 (= CP1, the
    /// hand rule off) is u + 0.05 = 34,406 on the wide grid, not cut to 2^15; the store receives exactly 1e18; at
    /// maturity the locked label y = 1 counts as covered, and its loss is 0: hop B scores the store value min(lane, 1)
    /// = y (D44; D43 as first written charged the over-forecast q - y).
    function test_d43_baseline_lockedMarket_publishedLaneCoversLockedLabel() public {
        _baseline(true);
        I.InitState memory st;
        (st.w, st.f, st.v) = fr.weights();
        for (uint256 m; m < 3; ++m) {
            tba[m] = tsa[m]; // u = 1, no flows
            st.tsa[m] = uint128(tsa[m]);
            st.tba[m] = uint128(tba[m]);
            st.theta[m][FR.TH_CP1] = 838_861; // +0.05
            st.theta[m][FR.TH_ENS] = -167_772; // ignored outside MODEL
        }
        fr.initState(keccak256(abi.encode(st)), st);
        _tick(); // init
        Vm.Log[] memory logs = _step(true); // T = 1: A, then B with the first status publish
        uint256[] memory words;
        for (uint256 k; k < logs.length; ++k) {
            if (logs[k].emitter == address(fr) && logs[k].topics[0] == COMMITTED) {
                words = abi.decode(logs[k].data, (uint256[]));
            }
        }
        assertEq(words.length, 3);
        for (uint256 m; m < 3; ++m) {
            assertEq((words[m] >> FR.LANE_PUB) & 0xffff, 34_406, "lane 192 = CP1 = u + 0.05, above 1");
            assertEq((words[m] >> FR.LANE_CP1) & 0xffff, 34_406);
        }
        Req[] memory rs = _requests(logs, address(fr));
        assertEq(rs.length, 1, "the first status publish");
        for (uint256 k; k < 3; ++k) {
            assertEq(rs[0].q90[k], 1e18, "the store receives exactly 1e18");
        }
        _ackInFlight();
        for (uint256 i; i < H; ++i) {
            logs = _step(true); // T = 2 .. 1 + H; the last one matures T = 1
        }
        uint256 seen;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter != address(fr) || logs[i].topics[0] != SCORED) continue;
            (, uint64 y, uint256 committed, bool covered) = abi.decode(logs[i].data, (uint8, uint64, uint256, bool));
            assertEq((committed >> FR.RING_TICK_SHIFT) & 0xffffff, 1);
            assertEq(y, 1e18);
            assertTrue(covered, "the locked label counts as covered");
            ++seen;
        }
        assertEq(seen, 3);
        I.ScoreView memory sv = fr.scores();
        assertEq(sv.nLabels, 3);
        assertEq(sv.lossPubWad, sv.lossRefWad, "the published predictor is CP1");
        for (uint8 m; m < 3; ++m) {
            I.SlotView memory v = fr.slotState(m);
            assertEq(v.covered, v.n, "covered");
            assertEq(v.thetaQ24[FR.TH_ENS], -167_772, "ENS's offset untouched outside MODEL");
        }
    }

    /* ------------------------------------------------- RR plumbing ------------------------------------------------ */

    address internal allocator = makeAddr("allocator");
    address internal vault = makeAddr("vault");
    uint256 internal constant RR_ACK = 0xee0cdc0224e2552ddce10a6ae9c2ddaeb2f930a1a53410bcc7592be71bd79396;

    function _wireRR() internal returns (ReallocationReactive rr) {
        rr = new ReallocationReactive(FR.CRON1000, 1);
        rr.setAllocator(BASE_SEPOLIA, allocator);
        rr.addVault(
            BASE_SEPOLIA,
            vault,
            ReallocationReactive.VaultParams({
                minGapBlocks: 1,
                ackTimeoutBlocks: 1847,
                heartbeatBlocks: 15_956,
                maxAttempts: 3,
                callbackGasLimit: 3_000_000,
                minFlowAssets: 0.5e18
            })
        );
        rr.transferOwnership(address(fr));
        fr.setRR(address(rr), BASE_SEPOLIA, vault, allocator);
        fr.acceptRrOwnership();
    }

    /// The allocator acks any RR request in flight (status 0, Executed), so that RR is idle again for the next poke.
    function _rrSettle(ReallocationReactive rr) internal {
        (, ReallocationReactive.VaultState memory st,) = rr.vaultInfo(BASE_SEPOLIA, vault);
        if (st.inFlight == 0) return;
        IReactive.LogRecord memory r;
        r.chainId = BASE_SEPOLIA;
        r.contractAddress = allocator;
        r.topic0 = RR_ACK;
        r.topic1 = uint160(vault);
        r.topic2 = st.inFlight;
        r.data = abi.encode(uint8(0), uint256(0), bytes(""));
        vm.prank(SYS);
        rr.react(r);
    }
}
