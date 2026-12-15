// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity ^0.8.25;

import {LidoLendScenarioBase} from "test/foundry/helpers/LidoLendScenarioBase.sol";
import {IRiskStewardDashboard} from "test/foundry/interfaces/LidoLend.sol";

/// @notice A fresh `LidoLendRiskStewardActions` from the `forge build` artifacts over the live
///         RiskStewardDashboard, registered in the deployed Easy Track, whose executor holds
///         `STEWARD_ADMIN_ROLE`. Appoints and removes a steward of the `weth-wsteth` market.
contract LidoLendRiskStewardActionsFreshFactoryTest is LidoLendScenarioBase {
    uint8 internal constant ADD_RISK_STEWARD = 0;
    uint8 internal constant REMOVE_RISK_STEWARD = 1;

    address internal steward = makeAddr("steward");

    function setUp() public override {
        super.setUp();

        _deployAndRegisterFactory(
            "LidoLendRiskStewardActions",
            abi.encode(creator, dashboard),
            abi.encodePacked(
                dashboard,
                IRiskStewardDashboard.addMarketSteward.selector,
                dashboard,
                IRiskStewardDashboard.removeMarketSteward.selector
            )
        );
    }

    function testFork_AddsThenRemovesSteward() external {
        uint256 stewardsBefore = dashboard.marketStewards(MARKET_ID).length;
        assertFalse(dashboard.isMarketSteward(MARKET_ID, steward), "steward before");

        bytes memory addCallData = _callData(ADD_RISK_STEWARD, steward);
        uint256 motionId = _createMotion(addCallData);

        assertFalse(dashboard.isMarketSteward(MARKET_ID, steward), "steward before enactment");

        _enactMotion(motionId, addCallData);

        assertTrue(dashboard.isMarketSteward(MARKET_ID, steward), "steward after addition");
        assertEq(
            dashboard.marketStewards(MARKET_ID).length,
            stewardsBefore + 1,
            "stewards after addition"
        );

        _createAndEnact(_callData(REMOVE_RISK_STEWARD, steward));

        assertFalse(dashboard.isMarketSteward(MARKET_ID, steward), "steward after removal");
        assertEq(
            dashboard.marketStewards(MARKET_ID).length, stewardsBefore, "stewards after removal"
        );
    }

    /// @dev The steward is appointed outside the motion while it waits: the factory's re-check at
    ///      enactment rejects it
    function testFork_RevertWhen_StewardAddedBeforeEnactment() external {
        bytes memory callData = _callData(ADD_RISK_STEWARD, steward);
        uint256 motionId = _createMotion(callData);

        vm.prank(evmScriptExecutor);
        dashboard.addMarketSteward(MARKET_ID, steward);

        _expectEnactRevert(motionId, callData, "STEWARD_ALREADY_ADDED");
    }

    /// @dev The steward is removed outside the motion while it waits: the factory's re-check at
    ///      enactment rejects it
    function testFork_RevertWhen_StewardRemovedBeforeEnactment() external {
        vm.prank(evmScriptExecutor);
        dashboard.addMarketSteward(MARKET_ID, steward);

        bytes memory callData = _callData(REMOVE_RISK_STEWARD, steward);
        uint256 motionId = _createMotion(callData);

        vm.prank(evmScriptExecutor);
        dashboard.removeMarketSteward(MARKET_ID, steward);

        _expectEnactRevert(motionId, callData, "STEWARD_NOT_FOUND");
    }

    function _callData(uint8 action, address account) private pure returns (bytes memory) {
        return _actionCallData(action, abi.encode(MARKET_ID, account));
    }
}
