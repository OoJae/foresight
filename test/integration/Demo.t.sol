// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { console2 } from "forge-std/console2.sol";

import { ForesightStrategy } from "../../src/vault/ForesightStrategy.sol";

import { MiniWindow } from "./MiniRehearsal.t.sol";

/// @notice `make demo` (spec-v1.2 D35, 5.5; build plan P4): the zero-wallet path. The Mini's window (KelpDAO ticks
/// 250-370) replayed in Foundry from the committed reports/mini-state/initstate.json under kind DEMO, arms A and B, the
/// RRs on the team's shipped `watchMarkets: []` (D34), by the identical bytecode, on the real Omni system contract
/// (reactive-test-lib). No key, no RPC, no tokens. REPLAY, no claims (spec-v1.2 5.5, 11).
///
/// It prints, and writes to `DEMO_OUT` (default reports/demo/demo.json; reports/tmp/ on the fixture):
/// - the event hash chain of every loop that reached a poke: `TierChanged` -> `setForecast` (the system contract's
///   callback request to the store) -> `ForecastAck` -> `RRPoked` -> `RebalanceProcessed`, each event by its log hash
///   keccak256(abi.encode(emitter, topics, data)), and the loop's chain hash (`MiniWindow`);
/// - every `explainVault` diff: each run of vault B whose Foresight plan differs from the bot's, from
///   `ForesightStrategy.explain` on that run's snapshot (what `explainVault` returned at that moment);
/// - the hero chart's series (`hero`, app/src/lib/site-data.ts `HeroSeries`; app/README.md "The hero chart's input"):
///   per tick the hero market's peak utilization and FR-LAB's published q90 as the store would receive it
///   (min(lane 192, 1), the lane committed at that tick), the network's marginal effect and the ensemble minus the
///   tuned rule (CP1) in signed bp, both as the store would receive them (spec-v1.2 7.8); the gate's open intervals;
///   vault B's runs (a Foresight poke or the team's own trigger); other lenders' withdrawals on that market (mainnet
///   Morpho Withdraw logs of the tape); and named moments.
/// Without `MINI_TAPE` it replays the whole synthetic fixture from the warm start's FR-LAB file instead (a harness
/// check, written under reports/tmp/fixture/); the Makefile's `demo-fixture` replays a fixture window from a fixture
/// mini-state. Assertions are about the run's integrity, never about what the forecasts did.
contract DemoTest is MiniWindow {
    string internal outPath;

    function setUp() public virtual {
        _setUpWindow(false);
        outPath = vm.envOr("DEMO_OUT", _defaultOut("reports/demo/demo.json", "demo/demo.json"));
        _guardOut(outPath);
    }

    function test_demo() public virtual {
        _assertInstall();
        _play();
        _assertReplayed();
        assertEq(mixMismatch, 0, "the recomputed mix equals every committed lane 192");
        _assertLoops();
        _printChain();
        _printDiffs();
        _printHero();
        _writeDemo(outPath, _label(real ? "" : "SYNTHETIC FIXTURE, not KelpDAO. "));
    }

    /// @dev Every loop that reached a poke has its setForecast and ForecastAck links.
    function _assertLoops() internal view {
        for (uint256 i; i < loops.length; ++i) {
            if (loops[i].hPoke == bytes32(0)) continue;
            assertTrue(loops[i].hSet != bytes32(0), "a poked loop has its setForecast");
            assertTrue(loops[i].hAck != bytes32(0), "a poked loop has its ForecastAck");
        }
    }

    function _label(string memory prefix) internal view returns (string memory) {
        return string.concat(
            prefix,
            "REPLAY, no claims: ",
            _windowWords(),
            "; the state computed by the identical bytecode in Foundry (stateHash ",
            vm.toString(fileState),
            "). make demo, Foundry."
        );
    }

    function _writeDemo(string memory path, string memory label) internal {
        uint256 nDiffs;
        for (uint256 i; i < runs.length; ++i) {
            if (_differs(i)) ++nDiffs;
        }
        string memory note = string.concat(
            "make demo (spec-v1.2 D35): REPLAY in Foundry, not live; DEMO (kind 2), no claims (spec-v1.2 5.5, 11). ",
            _windowWords(),
            ". chain: every loop that reached a poke, each event by keccak256(abi.encode(emitter, topics, data)) and ",
            "the loop by keccak256 of its five (0 for an absent link). diffs: every run of vault B whose Foresight plan ",
            "differs from the bot's (ForesightStrategy.explain on that run's snapshot). hero: per tick, the hero ",
            "market's peak utilization (the driver's mainnet mirror), FR-LAB's published q90 as the store would ",
            "receive it (min(lane 192, 1), committed at that tick), the network's marginal effect and the ensemble ",
            "minus the tuned rule (CP1) in bp as the store would receive them (spec-v1.2 7.8), the gate's open ",
            "intervals, vault B's runs, other lenders' withdrawals on that market, named moments."
        );
        string memory counts = string.concat(
            '{"publishes":',
            vm.toString(labPublishes),
            ',"pokes":',
            vm.toString(labPokes),
            ',"skippedPokes":',
            vm.toString(labSkips),
            ',"loops":',
            vm.toString(_pokedLoops()),
            ',"runsB":',
            vm.toString(runs.length),
            ',"diffs":',
            vm.toString(nDiffs),
            ',"heroTicks":',
            vm.toString(hT.length),
            ',"ticksWithoutCommit":',
            vm.toString(ticksNoCommit),
            "}"
        );
        string memory json = string.concat(
            _headJson(note),
            ',"counts":',
            counts,
            ',"chain":',
            _loopsJson(),
            ',"diffs":',
            _runsJson(false, true),
            ',"hero":',
            _heroJson(label),
            "}"
        );
        vm.createDir(_dirOf(path), true);
        vm.writeJson(json, path);
        console2.log("wrote", path);
    }

    function _printChain() internal view {
        console2.log(
            "=== make demo: REPLAY in Foundry, not live; DEMO, no claims. Event hash chain (TierChanged -> setForecast -> ForecastAck -> RRPoked -> RebalanceProcessed) ==="
        );
        console2.log(_windowWords());
        uint256 n;
        for (uint256 i; i < loops.length; ++i) {
            Loop storage p = loops[i];
            if (p.hPoke == bytes32(0)) continue;
            ++n;
            console2.log(
                string.concat(
                    "loop ",
                    vm.toString(n),
                    ": source tick ",
                    vm.toString(offset + p.tick),
                    ", epoch ",
                    vm.toString(p.epoch),
                    ", trigger ",
                    vm.toString(p.trigger),
                    ", request ",
                    vm.toString(p.requestId),
                    ", run ",
                    p.hRun == bytes32(0) ? "none" : _statusName(p.runStatus)
                )
            );
            console2.log(string.concat("  TierChanged        ", vm.toString(p.hTier)));
            console2.log(string.concat("  setForecast        ", vm.toString(p.hSet)));
            console2.log(string.concat("  ForecastAck        ", vm.toString(p.hAck)));
            console2.log(string.concat("  RRPoked            ", vm.toString(p.hPoke)));
            console2.log(string.concat("  RebalanceProcessed ", vm.toString(p.hRun)));
            console2.log(string.concat("  chain              ", vm.toString(_chainHash(p))));
        }
        if (n == 0) console2.log("no publish reached a poke in this window");
    }

    function _printDiffs() internal view {
        console2.log("=== explainVault diffs: runs of vault B where Foresight's plan differs from the bot's ===");
        uint256 n;
        for (uint256 i; i < runs.length; ++i) {
            if (!_differs(i)) continue;
            ++n;
            (ForesightStrategy.Trace memory tr, ForesightStrategy.MarketDiff[] memory d) =
                abi.decode(runs[i].explained, (ForesightStrategy.Trace, ForesightStrategy.MarketDiff[]));
            console2.log(
                string.concat(
                    "run at source tick ",
                    vm.toString(offset + runs[i].tick),
                    " (",
                    runs[i].byForesight ? "Foresight poke" : "team trigger",
                    ", ",
                    _statusName(runs[i].status),
                    "): need ",
                    _dec(tr.need, 1e18, 4),
                    " WETH, trimmed ",
                    _dec(tr.trimmed, 1e18, 4),
                    ", added ",
                    _dec(tr.added, 1e18, 4),
                    ", withdrawable bot/Foresight ",
                    _dec(tr.withdrawableBot, 1e18, 4),
                    "/",
                    _dec(tr.withdrawableForesight, 1e18, 4)
                )
            );
            for (uint256 m; m < d.length; ++m) {
                console2.log(
                    string.concat(
                        "  ",
                        _roleOfClone(d[m].id),
                        ": q90 ",
                        _dec(d[m].q90, 1e18, 4),
                        ", allocate bot/Foresight ",
                        _dec(d[m].botAllocated, 1e18, 4),
                        "/",
                        _dec(d[m].foresightAllocated, 1e18, 4),
                        ", deallocate bot/Foresight ",
                        _dec(d[m].botDeallocated, 1e18, 4),
                        "/",
                        _dec(d[m].foresightDeallocated, 1e18, 4)
                    )
                );
            }
        }
        if (n == 0) console2.log("no run of vault B in this window had a plan different from the bot's");
    }

    function _printHero() internal view {
        uint256 r = _heroRole();
        console2.log(string.concat("=== hero series: ", _marketName(r), " ==="));
        console2.log("time | peak u | published q90 | network effect bp | ensemble - rule bp | tier");
        for (uint256 i; i < hT.length; ++i) {
            uint256 e = hEns[i][r];
            console2.log(
                string.concat(
                    _hhmm(hT[i]),
                    " | ",
                    _dec(hPeak[i][r] > 1e18 ? 1e18 : hPeak[i][r], 1e18, 4),
                    " | ",
                    _dec(e > Q15_ONE ? Q15_ONE : e, Q15_ONE, 4),
                    " | ",
                    hNoNet[i][r] == NONE ? "n/a" : _bp(e, hNoNet[i][r]),
                    " | ",
                    _bp(e, hCp1[i][r]),
                    " | ",
                    _tierName(hTier[i])
                )
            );
        }
    }
}

/// @notice The loop bookkeeping of `make demo` on the synthetic fixture with the tier gate relaxed (LabStack's
/// test-only `permissiveLabTiers`), so that the gate opens and publishes reach the poke: a check of the harness, never
/// the Mini's configuration. It runs only without `MINI_TAPE` and writes reports/tmp/fixture/demo-open-gate/demo.json.
contract DemoOpenGateFixtureTest is DemoTest {
    function setUp() public override {
        if (bytes(vm.envOr("MINI_TAPE", string(""))).length != 0) return;
        _setUpWindow(true);
        outPath = "reports/tmp/fixture/demo-open-gate/demo.json";
    }

    function test_demo() public override {
        vm.skip(bytes(tapeDir).length != 0 || address(frLab) == address(0), "fixture only (MINI_TAPE is set)");
        _play();
        _assertReplayed();
        assertEq(mixMismatch, 0, "the recomputed mix equals every committed lane 192");
        _assertLoops();
        // At least one whole loop: TierChanged -> setForecast -> ForecastAck -> RRPoked -> RebalanceProcessed, and the
        // run it caused is recorded as a Foresight poke.
        bool whole;
        for (uint256 i; i < loops.length && !whole; ++i) {
            Loop storage p = loops[i];
            if (p.hTier == 0 || p.hSet == 0 || p.hAck == 0 || p.hPoke == 0 || p.hRun == 0) continue;
            for (uint256 j; j < runs.length; ++j) {
                if (runs[j].requestId == p.requestId && runs[j].byForesight) whole = true;
            }
        }
        assertTrue(whole, "a whole loop, its run recorded as a Foresight poke");
        _writeDemo(
            outPath,
            _label(
                "SYNTHETIC FIXTURE, not KelpDAO, with a relaxed tier gate (a harness check, not the Mini's configuration). "
            )
        );
    }
}
