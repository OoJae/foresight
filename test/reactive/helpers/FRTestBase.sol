// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Vm } from "forge-std/Vm.sol";
import { ReactiveTest } from "reactive-test-lib/ReactiveTest.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";
import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";

import { ForesightReactive } from "../../../src/reactive/ForesightReactive.sol";
import { IForesightReactive as I } from "../../../src/reactive/IForesightReactive.sol";
import { ForesightDefaults } from "../../../src/reactive/ForesightDefaults.sol";
import { FR, Core, Pub } from "../../../src/reactive/lib/FRStorage.sol";

/// @notice Shared fixture: a ForesightReactive instance wired as FR-LAB (TapeTick clock, the TapeDriver's mainnet-id
/// Morpho logs for M1, M2 and L, Aave WETH, a store on Base Sepolia), the real Omni system contract from
/// reactive-test-lib, and a small market simulator that keeps the "truth" the TapeTick carries.
/// `react()` is driven by pranking the system contract, as the team's ReallocationReactive tests do.
abstract contract FRTestBase is ReactiveTest {
    uint256 internal constant LASNA = 5_318_007;
    uint256 internal constant BASE_SEPOLIA = 84_532;
    address internal constant SYS = 0x8888888888888888888888888888888888888888;
    /// @dev 900,000 per reactive transaction; about 760,000 reach react(). CI asserts 60% of 760k (spec 4.5).
    uint256 internal constant TICK_GAS_CAP = 456_000;
    uint256 internal constant HOP_GAS_CAP = 300_000;
    uint256 internal constant TICK_SECONDS = 80;
    uint256 internal constant TICK_BLOCKS = 74; // 80 s of Lasna blocks (1.083 s)

    address internal driver = makeAddr("TapeDriver");
    address internal store = makeAddr("ForecastStore");
    address internal ownAdapter = makeAddr("ownAdapter");
    address internal weth = 0xC02aaA39b223FE8D0A0e5C4F27eAD9083C756Cc2;
    bytes32 internal constant TAPE_ID = keccak256("kelpdao-2026-04-18");

    bytes32[3] internal ids = [
        bytes32(0xb8fc70e82bc5bb53e773626fcc6a23f7eefa036918d7ef216ecfb1950a94a85e),
        bytes32(0x37e7484d642d90f14451f1910ba4b7b8e4c3ccdd0ec28f8b2bdb35479e472ba7),
        bytes32(0xd0e50cdac92fe2172043f5e0c36532c6369d24947e40968f34a5e8819ca9ec5d)
    ];
    bytes32[3] internal pubIds = [keccak256("clone-M1"), keccak256("clone-M2"), keccak256("clone-L")];

    ForesightReactive internal fr;

    /// @dev Simulated mainnet totals (the TapeTick truth) and the Aave rates.
    uint256[3] internal tsa;
    uint256[3] internal tba;
    uint256 internal aaveLr = 0.02e27;
    uint256 internal aaveVbr = 0.03e27;
    uint64 internal nextTick;

    /// @dev Origin-chain log coordinates (independent of the Reactive block number).
    mapping(uint256 => uint256) internal originBlock;
    uint256 internal logIdx;

    function _deploy(uint8 mode, uint8 H, bool split) internal {
        if (!_env.initialized) {
            vm.warp(1_750_000_000);
            vm.roll(1_000_000);
            _reactiveSetUp(LASNA);
        }
        nextTick = 0;
        fr = new ForesightReactive(_deployment(mode, H));
        vm.deal(address(fr), 10 ether);
        for (uint8 i; i < 3; ++i) {
            fr.setSlot(i, I.SlotConfig(uint64(BASE_SEPOLIA), driver, ids[i], pubIds[i], ownAdapter, false));
        }
        fr.setClock(FR.CLOCK_TAPE, BASE_SEPOLIA, driver, uint256(TAPE_ID));
        fr.setStore(BASE_SEPOLIA, store, 600_000, 20, 900);
        fr.setAave(BASE_SEPOLIA, driver, weth, 1500);
        if (split) fr.setFlags(FR.F_SPLIT);
        // KelpDAO-like starting totals: M1 40.1k ETH, M2 28.2k ETH, L 1.17k ETH, u ~ 0.85-0.9.
        tsa = [uint256(40_100e18), 28_200e18, 1_172e18];
        tba = [uint256(35_500e18), 24_000e18, 1_034e18];
    }

    /* ------------------------------------------------------------------------------------------------------------ */
    /*                                               LOG DELIVERY                                                   */
    /* ------------------------------------------------------------------------------------------------------------ */

    function _rec(uint256 chainId, address emitter, uint256 t0, uint256 t1, uint256 t2, uint256 t3, bytes memory data)
        internal
        returns (IReactive.LogRecord memory r)
    {
        uint256 b = ++originBlock[chainId];
        r.chainId = chainId;
        r.contractAddress = emitter;
        r.topic0 = t0;
        r.topic1 = t1;
        r.topic2 = t2;
        r.topic3 = t3;
        r.data = data;
        r.blockNumber = b;
        r.blockHash = uint256(keccak256(abi.encode("block", chainId, b)));
        r.txHash = uint256(keccak256(abi.encode("tx", chainId, b)));
        r.logIndex = 0;
        r.opCode = 4;
    }

    /// @notice Delivers one log as the system contract and returns the gas `react()` itself used.
    /// @dev Forge runs each top-level call of a test as its own transaction (isolation), so the raw measurement
    /// includes the 21,000 intrinsic gas and the calldata cost of that transaction, which the reactive network pays
    /// outside `react()`. They are subtracted here; `test_gas_harnessCalibration` checks the residual on an empty
    /// call. Storage and libraries are cold at the start of every such transaction, as in production.
    function _deployment(uint8 mode, uint8 H) internal pure returns (I.Deployment memory d) {
        d = ForesightDefaults.deployment(mode, 1);
        d.model.H = H;
    }

    function _deliverTo(ForesightReactive t, IReactive.LogRecord memory r) internal {
        vm.prank(SYS);
        t.react(r);
    }

    function _deliver(IReactive.LogRecord memory r) internal returns (uint256 used) {
        vm.prank(SYS);
        uint256 g = gasleft();
        fr.react(r);
        used = g - gasleft();
        uint256 intrinsic = _intrinsic(abi.encodeCall(IReactive.react, (r)));
        used = used > intrinsic ? used - intrinsic : 0;
    }

    function _intrinsic(bytes memory cd) internal pure returns (uint256 g) {
        g = 21_000;
        for (uint256 i; i < cd.length; ++i) {
            g += cd[i] == 0 ? 4 : 16;
        }
    }

    /// @dev Cools the contract, every library it links (found by scanning PUSH20 immediates recursively) and the
    /// system contract, so that a measurement pays cold access like a fresh reactive transaction.
    function _coolAll() internal {
        address[] memory seen = new address[](16);
        uint256 n = _collect(address(fr), seen, 0);
        for (uint256 i; i < n; ++i) {
            vm.cool(seen[i]);
        }
        vm.cool(SYS);
        vm.cool(address(fr));
    }

    function _collect(address a, address[] memory seen, uint256 n) internal view returns (uint256) {
        bytes memory code = a.code;
        for (uint256 i; i < code.length; ++i) {
            uint8 op = uint8(code[i]);
            if (op == 0x73 && i + 20 < code.length) {
                address t;
                assembly {
                    t := shr(96, mload(add(add(code, 33), i)))
                }
                bool known;
                for (uint256 k; k < n; ++k) {
                    if (seen[k] == t) known = true;
                }
                if (!known && t.code.length > 0 && t != SYS && n < seen.length) {
                    seen[n++] = t;
                    n = _collect(t, seen, n);
                }
            }
            if (op >= 0x60 && op <= 0x7f) i += op - 0x5f;
        }
        return n;
    }

    /* ------------------------------------------------------------------------------------------------------------ */
    /*                                               MORPHO, AAVE                                                   */
    /* ------------------------------------------------------------------------------------------------------------ */

    function _supply(uint256 m, uint256 a, address onBehalf) internal returns (uint256) {
        tsa[m] += a;
        return _deliver(
            _rec(BASE_SEPOLIA, driver, FR.MORPHO_SUPPLY, uint256(ids[m]), uint160(onBehalf), uint160(onBehalf), abi.encode(a, a))
        );
    }

    function _withdraw(uint256 m, uint256 a, address onBehalf) internal returns (uint256) {
        tsa[m] -= a;
        return _deliver(
            _rec(
                BASE_SEPOLIA,
                driver,
                FR.MORPHO_WITHDRAW,
                uint256(ids[m]),
                uint160(onBehalf),
                uint160(onBehalf),
                abi.encode(onBehalf, a, a)
            )
        );
    }

    function _borrow(uint256 m, uint256 a) internal returns (uint256) {
        tba[m] += a;
        address who = makeAddr("borrower");
        return _deliver(
            _rec(BASE_SEPOLIA, driver, FR.MORPHO_BORROW, uint256(ids[m]), uint160(who), uint160(who), abi.encode(who, a, a))
        );
    }

    function _repay(uint256 m, uint256 a) internal returns (uint256) {
        tba[m] -= a;
        address who = makeAddr("borrower");
        return _deliver(
            _rec(BASE_SEPOLIA, driver, FR.MORPHO_REPAY, uint256(ids[m]), uint160(who), uint160(who), abi.encode(a, a))
        );
    }

    function _aave(uint256 lr, uint256 vbr) internal returns (uint256) {
        aaveLr = lr;
        aaveVbr = vbr;
        return _deliver(
            _rec(
                BASE_SEPOLIA,
                driver,
                FR.AAVE_RDU,
                uint160(weth),
                0,
                0,
                abi.encode(lr, uint256(0), vbr, uint256(1e27), uint256(1e27))
            )
        );
    }

    /* ------------------------------------------------------------------------------------------------------------ */
    /*                                                  TICKS                                                       */
    /* ------------------------------------------------------------------------------------------------------------ */

    function _truth() internal view returns (uint256[] memory truth) {
        truth = new uint256[](8);
        truth[0] = 24_906_625 + nextTick;
        for (uint256 i; i < 3; ++i) {
            truth[1 + 2 * i] = uint256(ids[i]);
            truth[2 + 2 * i] = (tsa[i] << 128) | tba[i];
        }
        truth[7] = (aaveLr << 128) | aaveVbr;
    }

    function _tickRec(uint64 tickNo) internal returns (IReactive.LogRecord memory) {
        return _rec(
            BASE_SEPOLIA,
            driver,
            FR.TAPE_TICK,
            uint256(TAPE_ID),
            tickNo,
            0,
            abi.encode(uint64(1_776_538_800 + 80 * uint256(tickNo)), _truth())
        );
    }

    /// @dev Advances the Reactive chain by one tick (80 s, 74 blocks) and delivers the next TapeTick.
    function _tick() internal returns (uint256 used) {
        vm.warp(vm.getBlockTimestamp() + TICK_SECONDS);
        vm.roll(vm.getBlockNumber() + TICK_BLOCKS);
        used = _deliver(_tickRec(nextTick));
        ++nextTick;
    }

    /// @dev Split mode: the label word hop B handed to hop C (TickContinue(t, HOP_LEARN, yPacked)), as the network would
    /// deliver it; `learnDue` while that hop C has not been delivered.
    uint256 internal learnArg;
    bool internal learnDue;
    uint64 internal learnTick;

    /// @dev A TickContinue(t, hop, arg) record of `t_` (our own log on the Reactive chain).
    function _hopRec(ForesightReactive t_, uint64 t, uint256 hop, uint256 arg)
        internal
        returns (IReactive.LogRecord memory)
    {
        return _rec(LASNA, address(t_), FR.TICK_CONTINUE_V12, t, hop, 0, abi.encode(arg));
    }

    /// @dev Split mode: hop B, delivered as our own TickContinue(t, HOP_B, 0) one block later. Returns the gas react()
    /// used and hop B's logs. Records logs itself: logs recorded before the call are consumed.
    function _hopBLogs(uint64 t) internal returns (uint256 used, Vm.Log[] memory logs) {
        vm.roll(vm.getBlockNumber() + 1);
        vm.warp(vm.getBlockTimestamp() + 1);
        vm.recordLogs();
        used = _deliver(_hopRec(fr, t, FR.HOP_B, 0));
        logs = vm.getRecordedLogs();
        for (uint256 i; i < logs.length; ++i) {
            if (
                logs[i].emitter == address(fr) && uint256(logs[i].topics[0]) == FR.TICK_CONTINUE_V12
                    && uint256(logs[i].topics[2]) == FR.HOP_LEARN
            ) {
                learnArg = abi.decode(logs[i].data, (uint256));
                learnTick = uint64(uint256(logs[i].topics[1]));
                learnDue = true;
            }
        }
    }

    function _hopB(uint64 t) internal returns (uint256 used) {
        (used,) = _hopBLogs(t);
    }

    /// @dev Split mode: hop C (learn), delivered as our own TickContinue(t, HOP_LEARN, yPacked) with the word hop B
    /// handed over (0 if it handed none).
    function _hopC(uint64 t) internal returns (uint256 used) {
        vm.roll(vm.getBlockNumber() + 1);
        vm.warp(vm.getBlockTimestamp() + 1);
        used = _deliver(_hopRec(fr, t, FR.HOP_LEARN, learnTick == t ? learnArg : 0));
        learnDue = false;
    }

    /// @dev True when hop B handed tick t's labels to hop C and hop C has not been delivered yet.
    function _learnDue(uint64 t) internal view returns (bool) {
        return learnDue && learnTick == t;
    }

    /// @dev Split mode: a whole tick, A then B then (if due) C.
    function _tickSplit() internal {
        _tick();
        uint64 t = nextTick - 1;
        _hopB(t);
        if (_learnDue(t)) _hopC(t);
    }

    function _ack(uint64 epoch, uint8 status) internal returns (uint256) {
        bytes memory data = abi.encode(status, uint64(block.timestamp * 1000), uint8(0), bytes32(0), new bytes32[](0));
        return _deliver(_rec(BASE_SEPOLIA, store, FR.FORECAST_ACK, uint160(address(fr)), epoch, 0, data));
    }

    /// @dev A pseudo-random tick of exogenous flows: each market gets k events, sizes up to 1% of supply.
    function _randomFlows(uint256 seed, uint256 k) internal {
        for (uint256 j; j < k; ++j) {
            uint256 r = uint256(keccak256(abi.encode(seed, j)));
            uint256 m = r % 3;
            uint256 op = (r >> 8) % 4;
            uint256 a = tsa[m] * ((r >> 16) % 100 + 1) / 10_000;
            uint256 free = tsa[m] - tba[m];
            if (op == 0) _supply(m, a, makeAddr("lender"));
            else if (op == 1 && a < free) _withdraw(m, a, makeAddr("lender"));
            else if (op == 2 && a < free) _borrow(m, a);
            else if (op == 3 && a <= tba[m]) _repay(m, a);
        }
    }

    /// @dev Init tick (tick 0) then n ticks with random flows.
    function _run(uint256 n, uint256 seed) internal {
        if (nextTick == 0) _tick();
        for (uint256 i; i < n; ++i) {
            _randomFlows(uint256(keccak256(abi.encode(seed, nextTick))), 3);
            _tick();
        }
    }

    /* ------------------------------------------------------------------------------------------------------------ */
    /*                                           RECORDED PUBLISHES                                                 */
    /* ------------------------------------------------------------------------------------------------------------ */

    bytes32 internal constant CALLBACK_REQUEST_T0 = keccak256("CallbackRequest(uint256,address,address,uint8,bytes)");
    bytes32 internal constant PUBLISH_REQUESTED_T0 = keccak256("PublishRequested(uint64,uint8,uint32,uint8)");

    /// @dev One setForecast request (decoded from the system contract's CallbackRequest) and its PublishRequested
    /// trigger.
    struct Req {
        uint64 epoch;
        uint32 ttl;
        uint8 flags;
        uint8 trigger;
        uint64[] q90;
        bytes32 tag;
    }

    /// @dev Every setForecast request of `rc` among `logs`, in order.
    function _requests(Vm.Log[] memory logs, address rc) internal pure returns (Req[] memory out) {
        uint256 n;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == rc && logs[i].topics[0] == PUBLISH_REQUESTED_T0) ++n;
        }
        out = new Req[](n);
        uint256 k;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == SYS && logs[i].topics[0] == CALLBACK_REQUEST_T0) {
                if (address(uint160(uint256(logs[i].topics[2]))) != rc || k >= n) continue;
                (, bytes memory cfgBytes) = abi.decode(logs[i].data, (uint8, bytes));
                ISystemContract.CallbackConfiguration_V_1_0 memory cfg =
                    abi.decode(cfgBytes, (ISystemContract.CallbackConfiguration_V_1_0));
                bytes memory p = cfg.payload;
                bytes memory args = new bytes(p.length - 4);
                for (uint256 j; j < args.length; ++j) {
                    args[j] = p[j + 4];
                }
                Req memory r = out[k];
                bytes32[] memory pids;
                address rvm;
                (rvm, r.epoch, r.ttl, r.flags, pids, r.q90, r.tag) =
                    abi.decode(args, (address, uint64, uint32, uint8, bytes32[], uint64[], bytes32));
            } else if (logs[i].emitter == rc && logs[i].topics[0] == PUBLISH_REQUESTED_T0) {
                (,, out[k].trigger) = abi.decode(logs[i].data, (uint8, uint32, uint8));
                ++k;
            }
        }
    }

    /// @dev How many logs of `rc` among `logs` have topic0 `t0`.
    function _countOf(Vm.Log[] memory logs, address rc, bytes32 t0) internal pure returns (uint256 n) {
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == rc && logs[i].topics[0] == t0) ++n;
        }
    }

    function _core() internal view returns (Core memory) {
        return fr.core();
    }

    function _pub() internal view returns (Pub memory p) {
        (p,) = fr.pub();
    }
}
