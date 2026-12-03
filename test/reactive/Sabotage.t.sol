// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { IForesightReactive as I } from "../../src/reactive/IForesightReactive.sol";
import { FR } from "../../src/reactive/lib/FRStorage.sol";
import { FRTestBase } from "./helpers/FRTestBase.sol";

/// @notice D37, the sabotage test (spec-v1.2 2 D37, 11 "Safety rail"; build plan P1 `Sabotage.t.sol`). A healthy
/// FR-LAB (MODEL, split, TAPE_TEST, the default v1.2 configuration and gate) warms up on the synthetic three-market
/// fixture at u ~ 0.85 until its gate is CALIBRATED; its state is exported. A head whose output clamps to 0 is then
/// installed, through `initState`, into a fresh FR-LAB, as FR-LAB installs its warm start (`setKind(3, true)` ->
/// `initState`): W = 0 except a bias of -4.0 (frozen: `freezeBias`), so q*_ESN = clamp(-4 + ..., 0, 1) = 0 at every
/// commit; F keeps the healthy head (FROZEN = the end-of-warm-up model, theta_FRZ = theta_ESN), and the carried
/// offsets, Hedge book and coverage board are the warm-up's. The run continues at u ~ 0.85 and REPORTS, to
/// reports/sabotage.json:
/// (i) the ticks until the gate leaves CALIBRATED, and (ii) the ticks until ESN's Hedge weight (its cached m over the
/// sum of the five) is below 5% in each market.
/// There is no pass threshold on either count (spec D37); the gate test fails only if the gate never leaves CALIBRATED
/// within 2,000 ticks. Venue label: Foundry. Ticks are counted from `initState`: tick 1 is the init tick (it scores
/// nothing); the first labels of the installed state mature H + 1 = 9 ticks after it.
contract SabotageTest is FRTestBase {
    uint8 internal constant H = 8;
    uint256 internal constant MAX_TICKS = 2000;
    uint256 internal constant WARM_MAX = 800;
    uint256 internal constant SHARE_BPS = 500; // 5%
    /// @dev The broken head: bias lane 42 (word 5, bits 64..95) = -4.0 in Q24, every other lane 0.
    int32 internal constant BROKEN_BIAS = -67_108_864;

    struct Result {
        uint256 warmCalibratedAt; // the warm-up tick at which the healthy FR-LAB first became CALIBRATED
        uint256 warmExportTick;
        uint256 warmCoverageQ24;
        uint256 gateLeftAfter; // ticks after initState until the tier is below CALIBRATED (0: never)
        uint8 gateLeftTo;
        uint8 gateLeftReason;
        uint256 gateLeftCoverageQ24;
        uint256 esnShareAtGateLeaveBps; // market 0
        uint256[3] weightBelow5After; // per market, ticks after initState (0: never)
        uint256 ticksRun;
        uint256 commits; // commitments checked
        uint256 esnZero; // of which q*_ESN = 0
        uint256[3] uInstallQ24;
        uint256 uMinQ24;
        uint256 uMaxQ24;
    }

    function _share(uint8 m) internal view returns (uint256) {
        uint16[5] memory w = fr.slotState(m).mix;
        uint256 sum = uint256(w[0]) + w[1] + w[2] + w[3] + w[4];
        return sum == 0 ? 0 : uint256(w[FR.HX_ESN]) * 10_000 / sum;
    }

    function _scenario() internal returns (Result memory r) {
        // 1. Warm-up: the healthy FR-LAB until CALIBRATED under the default gate.
        _deploy(FR.MODE_MODEL, H, true);
        fr.setKind(3, true);
        _tick();
        for (uint256 i; i < WARM_MAX && fr.tier().tier != FR.TIER_CALIBRATED; ++i) {
            _randomFlows(uint256(keccak256(abi.encode("sabotage-warm", i))), 3);
            _tickSplit();
        }
        assertEq(fr.tier().tier, FR.TIER_CALIBRATED, "the healthy warm-up reaches CALIBRATED");
        r.warmCalibratedAt = _core().lastTick;
        r.warmExportTick = r.warmCalibratedAt;
        r.warmCoverageQ24 = fr.tier().coverageQ24;
        I.InitState memory st = fr.exportState();

        // 2. The sabotaged state: a head that clamps to 0; FROZEN = the healthy end-of-warm-up head.
        st.f = st.w;
        for (uint256 m; m < 3; ++m) {
            st.theta[m][FR.TH_FRZ] = st.theta[m][FR.TH_ESN];
        }
        delete st.w;
        st.w[5] = uint256(uint32(BROKEN_BIAS)) << 64;
        st.freezeBias = true;

        // 3. A fresh FR-LAB installs it, as FR-LAB installs its warm start.
        _deploy(FR.MODE_MODEL, H, true);
        fr.setKind(3, true);
        fr.initState(keccak256(abi.encode(st)), st);
        assertEq(fr.tier().tier, FR.TIER_CALIBRATED, "installed CALIBRATED (b-cov)");
        r.uMinQ24 = type(uint256).max;

        // 4. Run at u ~ 0.85.
        uint256 found;
        for (uint256 t = 1; t <= MAX_TICKS; ++t) {
            if (t > 1) _randomFlows(uint256(keccak256(abi.encode("sabotage-run", t))), 3);
            _tickSplit();
            r.ticksRun = t;
            if (t == 1) {
                for (uint8 m; m < 3; ++m) {
                    r.uInstallQ24[m] = fr.slotState(m).uQ24;
                }
                continue; // the init tick commits nothing
            }
            uint256 ringSlot = uint256(_core().lastTick) % (H + 1);
            for (uint8 m; m < 3; ++m) {
                ++r.commits;
                if ((fr.ring(m, ringSlot)[2] >> FR.LANE_ESN) & 0xffff == 0) ++r.esnZero;
                uint256 u = fr.slotState(m).uQ24;
                if (u < r.uMinQ24) r.uMinQ24 = u;
                if (u > r.uMaxQ24) r.uMaxQ24 = u;
                if (r.weightBelow5After[m] == 0 && _share(m) < SHARE_BPS) {
                    r.weightBelow5After[m] = t;
                    ++found;
                }
            }
            if (r.gateLeftAfter == 0 && fr.tier().tier < FR.TIER_CALIBRATED) {
                I.TierView memory tv = fr.tier();
                r.gateLeftAfter = t;
                r.gateLeftTo = tv.tier;
                r.gateLeftReason = tv.reason;
                r.gateLeftCoverageQ24 = tv.coverageQ24;
                r.esnShareAtGateLeaveBps = _share(0);
            }
            if (r.gateLeftAfter != 0 && found == 3) break;
        }
        _write(r);
    }

    function _write(Result memory r) internal {
        string memory w = string.concat(
            "[",
            vm.toString(r.weightBelow5After[0]),
            ", ",
            vm.toString(r.weightBelow5After[1]),
            ", ",
            vm.toString(r.weightBelow5After[2]),
            "]"
        );
        string memory u = string.concat(
            "[",
            vm.toString(r.uInstallQ24[0] * 10_000 >> 24),
            ", ",
            vm.toString(r.uInstallQ24[1] * 10_000 >> 24),
            ", ",
            vm.toString(r.uInstallQ24[2] * 10_000 >> 24),
            "]"
        );
        string memory head = string.concat(
            "{\n",
            '  "study": "D37 sabotage test (spec-v1.2 D37)",\n',
            '  "label": "Foundry",\n',
            '  "source": "test/reactive/Sabotage.t.sol",\n',
            '  "setup": "Healthy FR-LAB (MODEL, split, TAPE_TEST, default v1.2 configuration and gate, M = 3, H = 8) warmed',
            " up on the synthetic fixture until CALIBRATED; its exported state installed via initState into a fresh FR-LAB",
            " with the head W replaced by one that clamps to 0 (bias -4.0, frozen; F = the healthy head). Ticks are counted",
            ' from initState; tick 1 is the init tick.",\n',
            '  "warmupCalibratedAtTick": ',
            vm.toString(r.warmCalibratedAt),
            ",\n",
            '  "warmupWindowCoverageBps": ',
            vm.toString(r.warmCoverageQ24 * 10_000 >> 24),
            ",\n",
            '  "utilizationAtInstallBps": ',
            u,
            ",\n"
        );
        string memory body = string.concat(
            '  "utilizationRangeBps": [',
            vm.toString(r.uMinQ24 * 10_000 >> 24),
            ", ",
            vm.toString(r.uMaxQ24 * 10_000 >> 24),
            "],\n",
            '  "esnCommittedZero": "',
            vm.toString(r.esnZero),
            " of ",
            vm.toString(r.commits),
            '",\n',
            '  "gateLeavesCalibratedAfterTicks": ',
            vm.toString(r.gateLeftAfter),
            ",\n",
            '  "gateLeftTo": ',
            vm.toString(r.gateLeftTo),
            ",\n",
            '  "gateLeftReason": ',
            vm.toString(r.gateLeftReason),
            ",\n",
            '  "gateLeftWindowCoverageBps": ',
            vm.toString(r.gateLeftCoverageQ24 * 10_000 >> 24),
            ",\n"
        );
        string memory tail = string.concat(
            '  "esnHedgeShareAtGateLeaveBps": ',
            vm.toString(r.esnShareAtGateLeaveBps),
            ",\n",
            '  "hedgeWeightBelow5pctAfterTicks": ',
            w,
            ",\n",
            '  "ticksRun": ',
            vm.toString(r.ticksRun),
            ",\n",
            '  "maxTicks": ',
            vm.toString(MAX_TICKS),
            ",\n",
            '  "reasonCodes": "1 INTEGRITY, 2 NO_EVIDENCE, 4 MISCALIBRATED",\n',
            '  "note": "No pass threshold on either count (D37). Synthetic fixture, not a tape."\n',
            "}\n"
        );
        vm.writeFile("reports/sabotage.json", string.concat(head, body, tail));
        emit log_named_uint("warm-up: CALIBRATED at tick", r.warmCalibratedAt);
        emit log_named_uint("(i) ticks after initState until the gate leaves CALIBRATED", r.gateLeftAfter);
        emit log_named_uint("    to tier", r.gateLeftTo);
        emit log_named_uint("    reason", r.gateLeftReason);
        emit log_named_uint("(ii) ticks until ESN's Hedge weight < 5%, market 0", r.weightBelow5After[0]);
        emit log_named_uint("(ii) market 1", r.weightBelow5After[1]);
        emit log_named_uint("(ii) market 2", r.weightBelow5After[2]);
        emit log_named_uint("q*_ESN = 0 commits", r.esnZero);
        emit log_named_uint("of commits", r.commits);
    }

    /// (i): the gate must leave CALIBRATED within 2,000 ticks; the count is reported, not thresholded.
    function test_brokenNetwork_gateLeavesCalibrated_reportTicks() public {
        Result memory r = _scenario();
        assertEq(r.esnZero, r.commits, "the installed head clamps to 0 at every commit");
        assertGt(r.gateLeftAfter, 0, "the gate leaves CALIBRATED within 2,000 ticks");
    }

    /// (ii): ESN's Hedge weight below 5%, reported per market (no threshold, spec D37).
    function test_brokenNetwork_hedgeWeightBelow5pct_reportTicks() public {
        Result memory r = _scenario();
        assertEq(r.esnZero, r.commits, "the installed head clamps to 0 at every commit");
        for (uint256 m; m < 3; ++m) {
            emit log_named_uint("ESN weight < 5% after ticks (0 = not within the run)", r.weightBelow5After[m]);
        }
    }
}
