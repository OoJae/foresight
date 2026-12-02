// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console2 } from "forge-std/Script.sol";
import { stdJson } from "forge-std/StdJson.sol";
import { AbstractReactive } from "@reactive/src/base/AbstractReactive.sol";

/// @title TickContinueProbe (spike O2, docs/design/v1.2-build-plan.md section 4)
/// @notice v1.2 always splits a tick into three hops joined by this contract's own `TickContinue` log, and hop C now
/// receives the label word `yPacked` in the log's data instead of storage. Before any v1.2 deployment this probe checks
/// on Lasna, with the same mechanism (a log emitted inside `react()` and delivered back to the same contract through a
/// self-subscription):
///   1. every self-subscribed `TickContinue(uint64 indexed tick, uint8 indexed hop, uint256 yPacked)` is delivered;
///   2. its data word arrives intact (it must equal `expected(tick, hop)`);
///   3. reactions burning about hop C's gas (≈ 180k) and hop A's (≈ 290k) complete (no out-of-gas, a `Received` log).
/// On each cron tick, until `ticks` ticks have emitted, it emits two continues (hop 1 burns `burnSmall`, hop 2 burns
/// `burnLarge`). After the last tick it tries to unsubscribe its cron itself; `stop()` is the owner's fallback.
/// Pass: `received == 2 * ticks`, `bad == 0`, every `Received.burned` at or above its target. It holds no authority over
/// anything and steers nothing.
contract TickContinueProbe is AbstractReactive {
    /// @dev The v1.2 event (topic0 0x2bdc423aeed6d55a8f12a627db5bfa1137312ef81a22ac54c46e9c421d474f78).
    event TickContinue(uint64 indexed tick, uint8 indexed hop, uint256 yPacked);
    event Emitted(uint64 indexed tick);
    event Received(uint64 indexed tick, uint8 indexed hop, bool dataOk, uint256 gasAtEntry, uint256 burned);
    event CronReleased(bool selfUnsubscribed);

    address internal constant CRON_EMITTER = 0x0000000000000000000000000000000000fffFfF;
    uint256 public constant CONTINUE_TOPIC = uint256(keccak256("TickContinue(uint64,uint8,uint256)"));

    address public immutable owner;
    uint256 public immutable cronTopic;
    uint64 public immutable ticks;
    uint256 public immutable burnSmall;
    uint256 public immutable burnLarge;

    uint64 public emitted;
    uint64 public received;
    uint64 public bad;
    bool public cronOn;
    uint256 internal _sink;

    error Unauthorized();

    constructor(uint256 cronTopic_, uint64 ticks_, uint256 burnSmall_, uint256 burnLarge_) payable {
        owner = msg.sender;
        (cronTopic, ticks, burnSmall, burnLarge) = (cronTopic_, ticks_, burnSmall_, burnLarge_);
        SYSTEM.subscribe(block.chainid, address(this), CONTINUE_TOPIC, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(block.chainid, CRON_EMITTER, cronTopic_, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        cronOn = true;
    }

    /// @notice The data word hop `hop` of tick `tick` must carry.
    function expected(uint64 tick, uint8 hop) public view returns (uint256) {
        return uint256(keccak256(abi.encode(address(this), tick, hop)));
    }

    function react(LogRecord calldata log) external onlySystem {
        uint256 g0 = gasleft();
        if (log.topic0 == CONTINUE_TOPIC && log.contractAddress == address(this) && log.chainId == block.chainid) {
            uint64 t = uint64(log.topic1);
            uint8 hop = uint8(log.topic2);
            bool ok = log.data.length == 32 && abi.decode(log.data, (uint256)) == expected(t, hop);
            ++received;
            if (!ok) ++bad;
            uint256 target = hop == 1 ? burnSmall : burnLarge;
            uint256 x = _sink;
            while (g0 - gasleft() < target) {
                x = uint256(keccak256(abi.encode(x, t, hop)));
            }
            _sink = x;
            emit Received(t, hop, ok, g0, g0 - gasleft());
        } else if (log.topic0 == cronTopic && log.contractAddress == CRON_EMITTER) {
            if (emitted >= ticks) {
                if (cronOn) _releaseCron();
                return;
            }
            uint64 t = ++emitted;
            emit TickContinue(t, 1, expected(t, 1));
            emit TickContinue(t, 2, expected(t, 2));
            emit Emitted(t);
        }
    }

    /// @dev After the last tick: stop paying for cron reactions. Whether a reactive contract may unsubscribe from inside
    /// `react()` is itself unverified on Lasna, so a failure is recorded and `stop()` remains.
    function _releaseCron() internal {
        try SYSTEM.unsubscribe(block.chainid, CRON_EMITTER, cronTopic, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE)
        {
            cronOn = false;
            emit CronReleased(true);
        } catch {
            emit CronReleased(false);
        }
    }

    /// @notice Ends the spike: drops both subscriptions and returns `amount` of the balance.
    function stop(address payable to, uint256 amount) external {
        if (msg.sender != owner) revert Unauthorized();
        if (cronOn) {
            SYSTEM.unsubscribe(block.chainid, CRON_EMITTER, cronTopic, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
            cronOn = false;
        }
        SYSTEM.unsubscribe(block.chainid, address(this), CONTINUE_TOPIC, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        if (amount > 0) _pay(to, amount);
    }
}

/// @notice Spike O2 on Lasna. Phases (the file holds two contracts: run it with `--tc SpikeTickContinue`):
///   PHASE=deploy  deploy TickContinueProbe on Cron100 (≈ every 100 Lasna blocks, ≈ 110 s), TICKS ticks (default 10,
///                 so 20 deliveries, ≈ 18 min), funded with FUNDING (default 1.5 lREACT)
///   PHASE=stop    drop the subscriptions and return the balance minus a 0.05 margin
/// Check (read-only): `cast call <probe> 'received()(uint64)'`, `'bad()(uint64)'`, and the `Received` logs:
///   cast logs --rpc-url $LASNA_RPC --address <probe> 'Received(uint64,uint8,bool,uint256,uint256)'
/// Nothing here holds a key: pass --account / --private-key to forge script.
contract SpikeTickContinue is Script {
    using stdJson for string;

    string internal constant OUT = "reports/deployments/spike-o2.json";
    uint256 internal constant LASNA = 5_318_007;
    uint256 internal constant CRON100 = 0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70;

    function run() external {
        require(block.chainid == LASNA, "Lasna");
        bytes32 phase = keccak256(bytes(vm.envString("PHASE")));
        if (phase == keccak256("deploy")) {
            vm.startBroadcast();
            TickContinueProbe p = new TickContinueProbe{ value: vm.envOr("FUNDING", uint256(1.5 ether)) }(
                CRON100, uint64(vm.envOr("TICKS", uint256(10))), 180_000, 290_000
            );
            vm.stopBroadcast();
            vm.createDir("reports/deployments", true);
            vm.writeJson(vm.serializeAddress("o2", "probe", address(p)), OUT);
            console2.log("TickContinueProbe:", address(p));
        } else if (phase == keccak256("stop")) {
            TickContinueProbe p = TickContinueProbe(payable(vm.readFile(OUT).readAddress(".probe")));
            uint256 b = address(p).balance;
            vm.startBroadcast();
            p.stop(payable(p.owner()), b > 0.05 ether ? b - 0.05 ether : 0);
            vm.stopBroadcast();
        } else {
            revert("PHASE=deploy | stop");
        }
    }
}
