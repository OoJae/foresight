// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console2 } from "forge-std/Script.sol";
import { stdJson } from "forge-std/StdJson.sol";
import { AbstractReactive } from "@reactive/src/base/AbstractReactive.sol";
import { AbstractCallback } from "@reactive/src/base/AbstractCallback.sol";
import { IPayable } from "@reactive/src/interfaces/IPayable.sol";
import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";

/// @title MainnetProbe (spike S0.3)
/// @notice A probe reactive contract on Reactive mainnet (1597), subscribed exactly as FR-MAIN will be: Ethereum Morpho
/// Supply/Withdraw/Borrow/Repay/AccrueInterest/Liquidate on the three tape markets, Aave Core WETH ReserveDataUpdated,
/// and Cron100. It counts what arrives and, every `every` Cron100 ticks, sends a callback to `ProbeSink` on Base (8453)
/// carrying the counts. The questions S0.3 answers: are Ethereum-origin logs delivered, what does a day cost in REACT,
/// what is the Cron100 -> Base ack latency? It holds no authority over anything.
contract MainnetProbe is AbstractReactive {
    uint256 internal constant CRON100 = 0xb49937fb8970e19fd46d48f7e3fb00d659deac0347f79cd7cb542f0fc1503c70;
    uint256 internal constant AAVE_RDU = 0x804c9b842b2748a22bb64b345453a3de7ca54a6ca45ce00d415894979e22897a;
    address internal constant CRON_EMITTER = 0x0000000000000000000000000000000000fffFfF;

    address public owner;
    address public sink;
    uint256 public sinkChain;
    uint256 public every;
    uint32 public morphoEvents;
    uint32 public aaveEvents;
    uint32 public ticks;
    uint64 public sent;

    error Unauthorized();

    constructor() payable {
        owner = msg.sender;
    }

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    /// @notice Subscribes to the mainnet path. `topics` are the Morpho topic0s, `ids` the market ids.
    function configure(
        address morpho,
        uint256[] calldata topics,
        bytes32[] calldata ids,
        address aavePool,
        address weth,
        address sink_,
        uint256 sinkChain_,
        uint256 every_
    ) external onlyOwner {
        for (uint256 i; i < ids.length; ++i) {
            for (uint256 k; k < topics.length; ++k) {
                SYSTEM.subscribe(1, morpho, topics[k], uint256(ids[i]), REACTIVE_IGNORE, REACTIVE_IGNORE);
            }
        }
        SYSTEM.subscribe(1, aavePool, AAVE_RDU, uint256(uint160(weth)), REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(block.chainid, CRON_EMITTER, CRON100, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        (sink, sinkChain, every) = (sink_, sinkChain_, every_ == 0 ? 1 : every_);
    }

    function react(LogRecord calldata log) external onlySystem {
        if (log.chainId == 1) {
            if (log.topic0 == AAVE_RDU) ++aaveEvents;
            else ++morphoEvents;
            return;
        }
        if (log.topic0 != CRON100 || log.contractAddress != CRON_EMITTER) return;
        if (++ticks % every != 0 || sink == address(0)) return;
        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: sinkChain,
                recipient: sink,
                gasLimit: 200_000,
                payload: abi.encodeWithSignature(
                    "ack(address,uint64,uint32,uint32,uint32,uint64)",
                    address(0),
                    ++sent,
                    morphoEvents,
                    aaveEvents,
                    ticks,
                    uint64(block.number)
                )
            })
        );
    }

    function withdraw(address payable to, uint256 amount) external onlyOwner {
        _pay(to, amount);
    }
}

/// @notice Base: receives the probe's callbacks (proxy and rvmId checked) and logs them with BaseTime milliseconds.
contract ProbeSink is AbstractCallback {
    address internal constant BASE_TIME = 0x4200000000000000000000000000000000000030;

    event ProbeAck(
        uint64 indexed n, uint32 morphoEvents, uint32 aaveEvents, uint32 ticks, uint64 reactiveBlock, uint64 landedAtMs
    );

    constructor(IPayable proxy, address probe) payable AbstractCallback(proxy, probe) { }

    function ack(address rvmId, uint64 n, uint32 morphoEvents, uint32 aaveEvents, uint32 ticks, uint64 reactiveBlock)
        external
        onlyServiceProvider
        onlyCallbackSender(rvmId)
    {
        uint64 ms = uint64(block.timestamp) * 1000;
        (bool ok, bytes memory ret) = BASE_TIME.staticcall(abi.encodeWithSignature("timestampMs()"));
        if (ok && ret.length >= 32) {
            uint64 t = abi.decode(ret, (uint64));
            if (t != 0) ms = t;
        }
        emit ProbeAck(n, morphoEvents, aaveEvents, ticks, reactiveBlock, ms);
    }
}

/// @notice Spike S0.3 (spec section 11): the mainnet path, Ethereum -> Reactive mainnet -> Base. Phases:
///   PHASE=reactive   (Reactive mainnet 1597)  deploy MainnetProbe, funded with REACT (PROBE_FUNDING, default 5 REACT)
///   PHASE=base       (Base 8453)              deploy ProbeSink(proxy, probe), funded through the proxy's depositTo
///   PHASE=configure  (Reactive mainnet)       subscribe the probe (deploy/mainnet.json ids, Aave, Cron100), set sink
///   PHASE=stop       (Reactive mainnet)       withdraw the probe's remaining REACT (subscriptions then lapse in debt)
/// The file holds three contracts: run it with `forge script script/00_SpikeMainnetPath.s.sol --tc SpikeMainnetPath ...`.
/// Measure: event counts per hour from the probe's views; REACT burn from its balance; latency from ProbeAck
/// (landedAtMs) against the Reactive block's timestamp. Pass: delivered, and the numbers recorded in docs/.
contract SpikeMainnetPath is Script {
    using stdJson for string;

    string internal constant OUT = "reports/deployments/spike-s03.json";
    string internal constant CFG = "deploy/mainnet.json";

    function run() external {
        string memory c = vm.readFile(CFG);
        bytes32 phase = keccak256(bytes(vm.envString("PHASE")));
        if (phase == keccak256("reactive")) {
            require(block.chainid == c.readUint(".reactive.chainId"), "Reactive mainnet");
            vm.startBroadcast();
            MainnetProbe p = new MainnetProbe{ value: vm.envOr("PROBE_FUNDING", uint256(5 ether)) }();
            vm.stopBroadcast();
            vm.createDir("reports/deployments", true);
            vm.writeJson(vm.serializeAddress("s03", "probe", address(p)), OUT);
            console2.log("MainnetProbe:", address(p));
        } else if (phase == keccak256("base")) {
            require(block.chainid == c.readUint(".base.chainId"), "Base");
            address probe = vm.readFile(OUT).readAddress(".probe");
            address proxy = c.readAddress(".base.callbackProxy");
            vm.startBroadcast();
            ProbeSink s = new ProbeSink(IPayable(payable(proxy)), probe);
            (bool ok,) = proxy.call{ value: vm.envOr("SINK_FUNDING", uint256(0.002 ether)) }(
                abi.encodeWithSignature("depositTo(address)", address(s))
            );
            require(ok, "depositTo");
            vm.stopBroadcast();
            vm.serializeAddress("s03", "probe", probe);
            vm.createDir("reports/deployments", true);
            vm.writeJson(vm.serializeAddress("s03", "sink", address(s)), OUT);
            console2.log("ProbeSink:", address(s));
        } else if (phase == keccak256("configure")) {
            require(block.chainid == c.readUint(".reactive.chainId"), "Reactive mainnet");
            string memory j = vm.readFile(OUT);
            uint256[] memory topics = new uint256[](6);
            topics[0] = 0xedf8870433c83823eb071d3df1caa8d008f12f6440918c20d75a3602cda30fe0; // Supply
            topics[1] = 0xa56fc0ad5702ec05ce63666221f796fb62437c32db1aa1aa075fc6484cf58fbf; // Withdraw
            topics[2] = 0x570954540bed6b1304a87dfe815a5eda4a648f7097a16240dcd85c9b5fd42a43; // Borrow
            topics[3] = 0x52acb05cebbd3cd39715469f22afbf5a17496295ef3bc9bb5944056c63ccaa09; // Repay
            topics[4] = 0x9d9bd501d0657d7dfe415f779a620a62b78bc508ddc0891fbbd8b7ac0f8fce87; // AccrueInterest
            topics[5] = 0xa4946ede45d0c6f06a0f5ce92c9ad3b4751452d2fe0e25010783bcab57a67e41; // Liquidate
            vm.startBroadcast();
            MainnetProbe(payable(j.readAddress(".probe"))).configure(
                c.readAddress(".ethereum.morpho"),
                topics,
                c.readBytes32Array(".ethereum.marketIds"),
                c.readAddress(".ethereum.aavePool"),
                c.readAddress(".ethereum.weth"),
                j.readAddress(".sink"),
                c.readUint(".base.chainId"),
                vm.envOr("ACK_EVERY_TICKS", uint256(10))
            );
            vm.stopBroadcast();
        } else if (phase == keccak256("stop")) {
            require(block.chainid == c.readUint(".reactive.chainId"), "Reactive mainnet");
            MainnetProbe p = MainnetProbe(payable(vm.readFile(OUT).readAddress(".probe")));
            vm.startBroadcast();
            (, address me,) = vm.readCallers();
            p.withdraw(payable(me), address(p).balance);
            vm.stopBroadcast();
        } else {
            revert("PHASE=reactive | base | configure | stop");
        }
    }
}
