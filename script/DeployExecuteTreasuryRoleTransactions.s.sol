// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity ^0.8.25;

import {console} from "forge-std/console.sol";
import {EasyTrackScript} from "script/helpers/EasyTrackScript.sol";
import {Lido} from "script/helpers/Lido.sol";

/// @notice Deploys `ExecuteTreasuryRoleTransactions`. `run` reads the trusted caller, the
///         emergency Safe and the four modifiers from the environment, takes the executor and
///         Voting from the chain's addresses, and records the deployment.
contract DeployExecuteTreasuryRoleTransactions is EasyTrackScript {
    /// @dev The factory's `Config`, its one constructor argument
    struct Config {
        address trustedCaller;
        address evmScriptExecutor;
        address emergencySafe;
        address voting;
        address operatorModifier;
        address safetyModifier;
        address ordersModifier;
        address firstLossModifier;
    }

    function run() external {
        Lido.DAO memory dao = Lido.dao();
        Config memory config = Config({
            trustedCaller: vm.envAddress("TRUSTED_CALLER"),
            evmScriptExecutor: dao.evmScriptExecutor,
            emergencySafe: vm.envAddress("EMERGENCY_SAFE"),
            voting: dao.voting,
            operatorModifier: vm.envAddress("OPERATOR_MODIFIER"),
            safetyModifier: vm.envAddress("SAFETY_MODIFIER"),
            ordersModifier: vm.envAddress("ORDERS_MODIFIER"),
            firstLossModifier: vm.envAddress("FIRST_LOSS_MODIFIER")
        });

        console.log("Chain ID", block.chainid);
        console.log("Deployer", msg.sender);
        console.log("Trusted caller", config.trustedCaller);
        console.log("EVMScript executor", config.evmScriptExecutor);
        console.log("Emergency Safe", config.emergencySafe);
        console.log("Voting", config.voting);
        console.log("Operator modifier", config.operatorModifier);
        console.log("Safety modifier", config.safetyModifier);
        console.log("Orders modifier", config.ordersModifier);
        console.log("First-loss modifier", config.firstLossModifier);

        vm.startBroadcast();
        address factory = deploy(config);
        vm.stopBroadcast();

        console.log("Deployed ExecuteTreasuryRoleTransactions", factory);

        _recordDeployment(
            dao, "ExecuteTreasuryRoleTransactions", factory, _args(_arg(_fields(config)))
        );
    }

    function deploy(Config memory config) public returns (address) {
        return _deployArtifact("ExecuteTreasuryRoleTransactions", abi.encode(config));
    }

    /// @dev The config's fields in constructor order, for the deployment record
    function _fields(Config memory config) private pure returns (address[] memory fields) {
        fields = new address[](8);
        fields[0] = config.trustedCaller;
        fields[1] = config.evmScriptExecutor;
        fields[2] = config.emergencySafe;
        fields[3] = config.voting;
        fields[4] = config.operatorModifier;
        fields[5] = config.safetyModifier;
        fields[6] = config.ordersModifier;
        fields[7] = config.firstLossModifier;
    }
}
