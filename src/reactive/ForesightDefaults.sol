// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { IForesightReactive as I } from "./IForesightReactive.sol";

/// @title ForesightDefaults
/// @notice The documented default deployment of ForesightReactive v1.2 (docs/spec-v1.2.md 3.1, 3.2, 4.4, 7.5): every
/// value chosen on july-train only. Q24 values are round(x * 2^24), half to even; the FR-level twin and any parity rerun
/// use these integers, not the decimal values. Every value is a constructor argument or has an owner setter; deploy
/// scripts start from here. test/reactive/Admin.t.sol (`DefaultsTest`) pins every value.
/// - Model (spec-v1.2 3.2): H = 8 ticks, leak shift s = 1, head and LIN eta = 0.000625 (10,486), ACI gamma of ESN, LIN
///   and FRZ = 6.25e-5 (1,049), CP1 (= CPg) gamma = 2.5e-4 (4,194); the hand rule is disabled (handA = 2.0, never
///   reached; handB = 0; D12).
/// - Ensemble (spec-v1.2 3.2, 7.5): gamma CP2 5e-4 (8,389), CP3 1e-3 (16,777), ENS 7.8125e-6 (131); Hedge beta 1/81
///   (207,126); alpha 0 (D3).
/// - Tiers (spec-v1.2 4.4, identical for FR-LAB, FR-BASE, FR-E and FR-MAIN): coverage [0.86, 0.94] to open, [0.83,
///   0.97] to stay; n / H >= 100; < 10% dropped labels; a strike holds the gate 32 ticks; mean reference (CP1) loss >=
///   0.0005 per label; EARNED at min_j E_j >= 10 (ln 10), back to CALIBRATED below 5; drift tolerance 1e-5 in u. No
///   ratio test and no SKILL badge.
/// - Features (spec-v1.2 3.1): centre and inverse scale are `features.centreQ24` and `features.invScaleQ24` of
///   research/results/v2/config.json, i.e. round(c * 2^24) and round(2^24 / s) of the `scaler` block of
///   research/ensemble/train_choice.json (a test parses both files and asserts the equality). Lanes 5, 6, 7 and 9 (f6,
///   f7, f8, f10: not computed by the tick) get centre 0 and inverse scale 0, a guard. Against v1.1's defaults only f5
///   and f6 changed; f1's constants are identical.
/// - w0 = v0 = persistence + 0.02, unchanged: w[f1] = s1 / 4, bias = (c1 + 2) / 4 + 0.02. keccak256(abi.encode(w0)) =
///   0x1e42f5da3061331c258b84be84b0a911017ffaa16336f8f9df850b3045d92007, the research "init" weights hash [PR 2].
library ForesightDefaults {
    uint8 internal constant H = 8;

    function model() internal pure returns (I.ModelParams memory) {
        return I.ModelParams({
            H: H,
            leakShift: 1,
            etaQ24: 10_486, // 0.000625
            linEtaQ24: 10_486, // 0.000625
            gammaModelQ24: 1049, // 6.25e-5
            gammaLinQ24: 1049,
            gammaCpQ24: 4194, // 2.5e-4 (CP1 = CPg)
            gammaFrzQ24: 1049,
            handAQ24: 33_554_432, // 2.0: the hand rule is never reached (D12)
            handBQ24: 0
        });
    }

    function tiers() internal pure returns (I.TierParams memory) {
        return I.TierParams({
            eOpenQ24: 38_630_968, // ceil(ln 10 * 2^24)
            eCloseQ24: 27_001_888, // ceil(ln 5 * 2^24)
            dropMaxBps: 1000,
            holdTicks: 32,
            minLabelsPerH: 100,
            lossMinQ24: 8389, // 0.0005
            covOpenLoQ24: 14_428_406, // 0.86
            covOpenHiQ24: 15_770_583, // 0.94
            covCloseLoQ24: 13_925_089, // 0.83
            covCloseHiQ24: 16_273_900, // 0.97
            driftTolQ24: 168, // 1e-5
            maxTickGapSecs: 0
        });
    }

    /// @notice spec-v1.2 3.2 / 7.5: gammaCp2 8,389 (5e-4), gammaCp3 16,777 (1e-3), gammaEns 131 (7.8125e-6), beta
    /// 207,126 (1/81), alpha 0 (D3).
    function ens() internal pure returns (I.EnsParams memory) {
        return I.EnsParams({
            gammaCp2Q24: 8389, gammaCp3Q24: 16_777, gammaEnsQ24: 131, betaQ24: 207_126, alphaQ24: 0
        });
    }

    /// @notice research/results/v2/config.json `features.centreQ24`, lanes 5, 6, 7 and 9 set to 0.
    function centreQ24() internal pure returns (int32[10] memory) {
        return [int32(28_416_960), 33_436_368, 2822, 2100, 1092, 0, 0, 0, 4008, 0];
    }

    /// @notice research/results/v2/config.json `features.invScaleQ24`, lanes 5, 6, 7 and 9 set to 0.
    function invScaleQ24() internal pure returns (uint32[10] memory) {
        return [uint32(36_336_118), 11_171_708, 87_483_301, 702_959_546, 243_004_579, 0, 0, 0, 337_484_424, 0];
    }

    function deployment(uint8 mode, uint8 kind) internal pure returns (I.Deployment memory d) {
        d.mode = mode;
        d.kind = kind;
        d.model = model();
        d.tiers = tiers();
        d.ens = ens();
        d.centreQ24 = centreQ24();
        d.invScaleQ24 = invScaleQ24();
        d.w0[4] = 0x1d8cde; // lane 32 (f1): 0.11543071 * 2^24
        d.w0[5] = 0xf185a80000000000000000; // lane 42 (bias): 0.94344570 * 2^24
        d.v0[0] = 0x1d8cde;
        d.v0[1] = 0xf185a80000000000000000;
    }
}
