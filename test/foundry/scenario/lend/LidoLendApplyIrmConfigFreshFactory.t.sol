// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity ^0.8.25;

import {LidoLendScenarioBase} from "test/foundry/helpers/LidoLendScenarioBase.sol";
import {
    IAdaptiveCurveConfig,
    IAdaptiveCurveIrm,
    ILidoLendCore
} from "test/foundry/interfaces/LidoLend.sol";

/// @notice A fresh `LidoLendApplyIrmConfig` from the `forge build` artifacts over the live core,
///         IrmRouter and AdaptiveCurveIrm, registered in the deployed Easy Track, whose executor
///         is the curve's manager. Applies a new curve config to the `weth-wsteth` market, after
///         accruing its interest.
contract LidoLendApplyIrmConfigFreshFactoryTest is LidoLendScenarioBase {
    int256 internal constant TARGET_UTILIZATION = 0.85e18;
    int256 internal constant OTHER_TARGET_UTILIZATION = 0.8e18;

    address internal newConfig;
    IAdaptiveCurveConfig.AdaptiveCurveParams internal newParams;

    function setUp() public override {
        super.setUp();

        _deployAndRegisterFactory(
            "LidoLendApplyIrmConfig",
            abi.encode(creator, core, irmRouter, adaptiveCurveIrm),
            abi.encodePacked(
                core,
                ILidoLendCore.accrueInterest.selector,
                adaptiveCurveIrm,
                IAdaptiveCurveIrm.applyIrmConfig.selector
            )
        );

        // The live curve with another target utilization
        newParams =
            IAdaptiveCurveConfig(adaptiveCurveIrm.marketCurveConfig(MARKET_ID)).getCurveParams();
        newParams.targetUtilization = newParams.targetUtilization != TARGET_UTILIZATION
            ? TARGET_UTILIZATION
            : OTHER_TARGET_UTILIZATION;
        newConfig = _deployArtifact("AdaptiveCurveConfigStub", abi.encode(newParams));
    }

    function testFork_AppliesConfigAfterAccruingInterest() external {
        address configBefore = adaptiveCurveIrm.marketCurveConfig(MARKET_ID);
        bytes memory callData = abi.encode(MARKET_ID, newConfig);

        uint256 motionId = _createMotion(callData);

        // Interest accrues up to the enactment, which settles it before the curve changes
        _passMotionDuration();
        uint256 enactedAt = vm.getBlockTimestamp();

        vm.prank(stranger);
        easyTrack.enactMotion(motionId, callData);

        assertEq(adaptiveCurveIrm.marketCurveConfig(MARKET_ID), newConfig, "config after enactment");
        assertNotEq(configBefore, newConfig, "the config is a change");
        assertEq(core.market(MARKET_ID).lastUpdate, enactedAt, "interest accrued at enactment");
        assertEq(
            abi.encode(IAdaptiveCurveConfig(newConfig).getCurveParams()),
            abi.encode(newParams),
            "curve params after enactment"
        );
    }

    /// @dev The market is paused while the motion waits: the factory's re-check at enactment
    ///      rejects it
    function testFork_RevertWhen_MarketPausedBeforeEnactment() external {
        bytes memory callData = abi.encode(MARKET_ID, newConfig);
        uint256 motionId = _createMotion(callData);

        // The breaker, a PAUSER_ROLE holder, pauses the market past the motion's end
        uint256 pauseDuration = 2 * easyTrack.motionDuration();

        vm.prank(address(circuitBreaker));
        controller.pauseFor(pauseDuration);

        assertTrue(controller.isPaused(), "setup: market paused");

        _expectEnactRevert(motionId, callData, "MARKET_PAUSED");
    }

    function testFork_RevertWhen_MarketNotFound() external {
        vm.prank(creator);
        vm.expectRevert("MARKET_NOT_FOUND");
        easyTrack.createMotion(evmScriptFactory, abi.encode(bytes32(uint256(1)), newConfig));
    }
}
