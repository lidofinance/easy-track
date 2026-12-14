// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity ^0.8.25;

import {console} from "forge-std/console.sol";
import {EasyTrackScript} from "script/helpers/EasyTrackScript.sol";
import {Lido} from "script/helpers/Lido.sol";

/// @notice Deploys `ReportNESTRevenueLines`. `run` reads the trusted caller and the NEST
///         `ReportedRevenueSource` from the environment and records the deployment.
contract DeployReportNESTRevenueLines is EasyTrackScript {
    function run() external {
        Lido.DAO memory dao = Lido.dao();
        address trustedCaller = vm.envAddress("TRUSTED_CALLER");
        address reportedRevenueSource = vm.envAddress("REPORTED_REVENUE_SOURCE");

        console.log("Chain ID", block.chainid);
        console.log("Deployer", msg.sender);
        console.log("Trusted caller", trustedCaller);
        console.log("Reported revenue source", reportedRevenueSource);

        vm.startBroadcast();
        address factory = deploy(trustedCaller, reportedRevenueSource);
        vm.stopBroadcast();

        console.log("Deployed ReportNESTRevenueLines", factory);

        _recordDeployment(
            dao,
            "ReportNESTRevenueLines",
            factory,
            _args(_arg(trustedCaller), _arg(reportedRevenueSource))
        );
    }

    function deploy(address trustedCaller, address reportedRevenueSource) public returns (address) {
        return
            _deployArtifact(
                "ReportNESTRevenueLines", abi.encode(trustedCaller, reportedRevenueSource)
            );
    }
}
