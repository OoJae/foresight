// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { IForesightReactive as I } from "./IForesightReactive.sol";

/// @title ForesightDefaults
/// @notice The documented default deployment of ForesightReactive. `research/config.json` was not present when this was
/// written, so the values come from the `config` and `scaler` blocks of `research/results/main.json` (spike S0.1,
/// tuned on july-train). Every value is a constructor argument or has an owner setter; deploy scripts start from here.
/// These are the S0.1 v1 values. The 2026-12 review's v2 rerun (research/results/v2/, research now using the chain's
/// reservoir and feature definitions) tunes H = 8, s = 1 and new feature constants; adopting it is PREREG DECIDE-6.
/// - H = 12 ticks, leak shift s = 2, eta = 0.01, LIN eta = 0.005, gamma (model, LIN, CP*, FROZEN) = 0.001;
///   hand rule a = 0.94, b = 0.01. (The build brief's fallback was H = 12, eta = 0.02, gamma = 0.002, s = 1; the
///   research result supersedes it.)
/// - Feature centre = July mean, scale = max(std, max|f - c| / 4) (research/model.py FeatureScaler), as Q24.
/// - w0 = v0 = persistence + 0.02: w[f1] = s1 / 4, bias = (c1 + 2) / 4 + 0.02. keccak256(abi.encode(w0)) =
///   0x1e42f5da3061331c258b84be84b0a911017ffaa16336f8f9df850b3045d92007, the research "init" weights hash.
/// - Tiers (spec 4.3): ratio 1.05 to open, 1.10 to close; coverage [0.86, 0.94] to open, [0.83, 0.97] to stay;
///   n / H >= 100; < 10% dropped labels; a strike holds the gate 32 ticks; mean reference loss >= 0.0005;
///   EARNED at min_j E_j >= 10 (ln 10), back to CALIBRATED below 5; SKILL badge at 20; drift tolerance 1e-5 in u.
library ForesightDefaults {
    uint8 internal constant H = 12;

    function model() internal pure returns (I.ModelParams memory) {
        return I.ModelParams({
            H: H,
            leakShift: 2,
            etaQ24: 167_772, // 0.01
            linEtaQ24: 83_886, // 0.005
            gammaModelQ24: 16_777, // 0.001
            gammaLinQ24: 16_777,
            gammaCpQ24: 16_777,
            gammaFrzQ24: 16_777,
            handAQ24: 15_770_583, // 0.94
            handBQ24: 167_772 // 0.01
         });
    }

    function tiers() internal pure returns (I.TierParams memory) {
        return I.TierParams({
            eOpenQ24: 38_630_968, // ceil(ln 10 * 2^24)
            eCloseQ24: 27_001_888, // ceil(ln 5 * 2^24)
            eSkillQ24: 50_260_048, // ceil(ln 20 * 2^24)
            dropMaxBps: 1000,
            holdTicks: 32,
            minLabelsPerH: 100,
            lossMinQ24: 8389, // 0.0005
            ratioOpenQ24: 17_616_077, // 1.05
            ratioCloseQ24: 18_454_938, // 1.10
            covOpenLoQ24: 14_428_406, // 0.86
            covOpenHiQ24: 15_770_583, // 0.94
            covCloseLoQ24: 13_925_089, // 0.83
            covCloseHiQ24: 16_273_900, // 0.97
            driftTolQ24: 168, // 1e-5
            maxTickGapSecs: 0
        });
    }

    function deployment(uint8 mode, uint8 kind) internal pure returns (I.Deployment memory d) {
        d.mode = mode;
        d.kind = kind;
        d.model = model();
        d.tiers = tiers();
        d.centreQ24 = [int32(28_416_960), 33_436_368, 2822, 2100, 1092, -2569, 145_590, 68_073, 4008, 183_918];
        d.invScaleQ24 = [
            uint32(36_336_118),
            11_171_708,
            87_483_301,
            702_959_546,
            243_004_736,
            140_701_585,
            88_456_933,
            67_382_264,
            337_484_424,
            88_731_876
        ];
        d.w0[4] = 0x1d8cde; // lane 32 (f1): 0.11543071 * 2^24
        d.w0[5] = 0xf185a80000000000000000; // lane 42 (bias): 0.94344570 * 2^24
        d.v0[0] = 0x1d8cde;
        d.v0[1] = 0xf185a80000000000000000;
    }
}
