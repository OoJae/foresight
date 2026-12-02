// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console2 } from "forge-std/Script.sol";
import { stdJson } from "forge-std/StdJson.sol";
import { AbstractReactive } from "@reactive/src/base/AbstractReactive.sol";

import { ReallocationReactive } from "@team/ReallocationReactive.sol";
import { ReactiveAllocator } from "@team/ReactiveAllocator.sol";

/// @notice Base Sepolia: a trigger the spike RC subscribes to. Anyone may ping; each ping is one poke attempt.
contract SpikePing {
    /// @dev topic0 = keccak256("Ping(uint256)").
    event Ping(uint256 indexed n);

    uint256 public n;

    function ping() external {
        emit Ping(++n);
    }
}

/// @title SpikePoker (spike S0.2)
/// @notice An FR-like reactive contract that owns the team's unmodified ReallocationReactive and, inside its own
/// `react()`, pokes it synchronously, with exactly FR's gating (spec 5.4): read `paused()` and
/// `vaultInfo(chainId, vault)`, and call `poke` only when RR's state machine is idle (no request in flight, no
/// failures, no attempts, min gap passed). The question S0.2 answers on Lasna: does the callback RR then requests
/// reach the team's allocator on Base Sepolia, with rvmId = RR (not this contract)? Pass: 10/10.
contract SpikePoker is AbstractReactive {
    uint256 public constant PING_TOPIC = uint256(keccak256("Ping(uint256)"));

    address public owner;
    ReallocationReactive public rr;
    uint256 public chainId;
    address public vault;

    event Poked(uint256 indexed n);
    event Skipped(uint256 indexed n, uint8 reason);

    error Unauthorized();

    constructor() payable {
        owner = msg.sender;
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    /// @notice Points the spike at the RR it owns (after `acceptRr`) and subscribes to the ping emitter.
    function configure(ReallocationReactive rr_, uint256 chainId_, address vault_, uint256 pingChain, address pinger)
        external
        onlyOwner
    {
        (rr, chainId, vault) = (rr_, chainId_, vault_);
        SYSTEM.subscribe(pingChain, pinger, PING_TOPIC, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
    }

    function acceptRr(ReallocationReactive rr_) external onlyOwner {
        rr_.acceptOwnership();
    }

    /// @notice Hands the RR back (end of the spike).
    function releaseRr(address to) external onlyOwner {
        rr.transferOwnership(to);
    }

    function react(LogRecord calldata log) external onlySystem {
        if (log.topic0 != PING_TOPIC) return;
        uint256 n = log.topic1;
        try rr.paused() returns (bool p) {
            if (p) return _skip(n, 3);
        } catch {
            return _skip(n, 2);
        }
        try rr.vaultInfo(chainId, vault) returns (
            ReallocationReactive.VaultParams memory prm, ReallocationReactive.VaultState memory s, bytes32[] memory
        ) {
            if (s.inFlight != 0) return _skip(n, 4);
            if (s.failures != 0) return _skip(n, 5);
            if (s.attempts != 0) return _skip(n, 6);
            if (s.sentAt != 0 && block.number < uint256(s.sentAt) + prm.minGapBlocks) return _skip(n, 7);
        } catch {
            return _skip(n, 2);
        }
        try rr.poke{ gas: 400_000 }(chainId, vault) {
            emit Poked(n);
        } catch {
            _skip(n, 8);
        }
    }

    function _skip(uint256 n, uint8 reason) internal {
        emit Skipped(n, reason);
    }

    function withdraw(address payable to, uint256 amount) external onlyOwner {
        _pay(to, amount);
    }
}

/// @notice Spike S0.2 (spec section 11): the nested poke on Lasna and Base Sepolia, end to end. Phases:
///   PHASE=ping-deploy (Base Sepolia)   deploy SpikePing
///   PHASE=lasna       (Lasna)          deploy a team RR (Cron1000) and SpikePoker; RR: setAllocator(ALLOCATOR),
///                                      addVault(VAULT, spike params); hand the RR to SpikePoker; subscribe to pings
///   PHASE=sender      (Base Sepolia)   ALLOCATOR.setReactiveSender(spike RR) (the allocator's owner)
///   PHASE=ping        (Base Sepolia)   one ping; run it 10 times, each at least the min gap apart
///   PHASE=teardown    (Lasna)          take the RR back, pause it, return the leftover lREACT of RR and SpikePoker
///   PHASE=restore     (Base Sepolia)   ALLOCATOR.setReactiveSender(PREVIOUS_SENDER) (skip it when the allocator had
///                                      no RR yet: the Mini profile's wire-base sets RR-B as sender)
/// ALLOCATOR / VAULT: any team allocator and a vault it has registered (the Mini profile's allocator B and vault B
/// work). Pass: 10 RebalanceProcessed acks for the RR's request ids, each with status Executed, NoOp or Cooldown
/// (the allocator only accepts rvmId = its reactive sender, so an accepted run proves rvmId = RR). Count them with
///   cast logs --rpc-url $BASE_SEPOLIA_RPC --address $ALLOCATOR 'RebalanceProcessed(address,uint64,uint8,uint256,bytes)'
/// Nothing here holds a key: pass --account / --private-key to forge script.
/// The file holds three contracts: run it with `forge script script/00_SpikeNestedPoke.s.sol --tc SpikeNestedPoke ...`.
contract SpikeNestedPoke is Script {
    using stdJson for string;

    string internal constant OUT = "reports/deployments/spike-s02.json";
    uint256 internal constant BASE_SEPOLIA = 84_532;
    uint256 internal constant LASNA = 5_318_007;
    uint256 internal constant CRON1000 = 0xe20b31294d84c3661ddc8f423abb9c70310d0cf172aa2714ead78029b325e3f4;

    function run() external {
        bytes32 phase = keccak256(bytes(vm.envString("PHASE")));
        if (phase == keccak256("ping-deploy")) {
            require(block.chainid == BASE_SEPOLIA, "Base Sepolia");
            vm.startBroadcast();
            SpikePing p = new SpikePing();
            vm.stopBroadcast();
            vm.createDir("reports/deployments", true);
            vm.writeJson(vm.serializeAddress("s02", "ping", address(p)), OUT);
        } else if (phase == keccak256("lasna")) {
            require(block.chainid == LASNA, "Lasna");
            string memory j = vm.readFile(OUT);
            address ping = j.readAddress(".ping");
            address allocator = vm.envAddress("ALLOCATOR");
            address vault = vm.envAddress("VAULT");
            vm.startBroadcast();
            ReallocationReactive rr = new ReallocationReactive{ value: vm.envOr("RR_FUNDING", uint256(2 ether)) }(CRON1000, 1);
            SpikePoker poker = new SpikePoker{ value: vm.envOr("POKER_FUNDING", uint256(2 ether)) }();
            rr.setAllocator(BASE_SEPOLIA, allocator);
            // A short min gap so ten pings fit in a few minutes; the rest are the team defaults in Lasna blocks.
            rr.addVault(
                BASE_SEPOLIA,
                vault,
                ReallocationReactive.VaultParams({
                    minGapBlocks: uint64(vm.envOr("MIN_GAP_BLOCKS", uint256(60))),
                    ackTimeoutBlocks: 1847,
                    heartbeatBlocks: 15_956,
                    maxAttempts: 3,
                    callbackGasLimit: 3_000_000,
                    minFlowAssets: 0.5e18
                })
            );
            rr.transferOwnership(address(poker));
            poker.acceptRr(rr);
            poker.configure(rr, BASE_SEPOLIA, vault, BASE_SEPOLIA, ping);
            vm.stopBroadcast();
            vm.serializeAddress("s02", "ping", ping);
            vm.serializeAddress("s02", "rr", address(rr));
            string memory out = vm.serializeAddress("s02", "poker", address(poker));
            vm.createDir("reports/deployments", true);
            vm.writeJson(out, OUT);
            console2.log("spike RR:", address(rr));
            console2.log("SpikePoker:", address(poker));
        } else if (phase == keccak256("sender")) {
            require(block.chainid == BASE_SEPOLIA, "Base Sepolia");
            address rr = vm.readFile(OUT).readAddress(".rr");
            vm.startBroadcast();
            ReactiveAllocator(payable(vm.envAddress("ALLOCATOR"))).setReactiveSender(rr);
            vm.stopBroadcast();
        } else if (phase == keccak256("ping")) {
            require(block.chainid == BASE_SEPOLIA, "Base Sepolia");
            vm.startBroadcast();
            SpikePing(vm.readFile(OUT).readAddress(".ping")).ping();
            vm.stopBroadcast();
        } else if (phase == keccak256("teardown")) {
            // End of the spike on Lasna: take the RR back from SpikePoker, pause it (drops every subscription, so it
            // stops reacting and paying), and return what is left of both contracts' lREACT, keeping a 0.05 margin
            // each for reactions charged between this simulation and the broadcast.
            require(block.chainid == LASNA, "Lasna");
            string memory j = vm.readFile(OUT);
            ReallocationReactive rr = ReallocationReactive(payable(j.readAddress(".rr")));
            SpikePoker poker = SpikePoker(payable(j.readAddress(".poker")));
            address payable me = payable(poker.owner());
            vm.startBroadcast();
            poker.releaseRr(me);
            rr.acceptOwnership();
            rr.pause();
            uint256 rb = address(rr).balance;
            if (rb > 0.05 ether) rr.withdrawNative(me, rb - 0.05 ether);
            uint256 pb = address(poker).balance;
            if (pb > 0.05 ether) poker.withdraw(me, pb - 0.05 ether);
            vm.stopBroadcast();
        } else if (phase == keccak256("restore")) {
            require(block.chainid == BASE_SEPOLIA, "Base Sepolia");
            vm.startBroadcast();
            ReactiveAllocator(payable(vm.envAddress("ALLOCATOR"))).setReactiveSender(vm.envAddress("PREVIOUS_SENDER"));
            vm.stopBroadcast();
        } else {
            revert("PHASE=ping-deploy | lasna | sender | ping | teardown | restore");
        }
    }
}
