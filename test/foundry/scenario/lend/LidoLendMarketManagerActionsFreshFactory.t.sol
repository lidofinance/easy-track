// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity ^0.8.25;

import {LidoLendScenarioBase} from "test/foundry/helpers/LidoLendScenarioBase.sol";
import {
    CollateralActivationConfig,
    ILidoLendOwner,
    SettlementConfig
} from "test/foundry/interfaces/LidoLend.sol";

/// @notice A fresh `LidoLendMarketManagerActions` from the `forge build` artifacts over the live
///         LidoLendOwner, registered in the deployed Easy Track, whose executor holds
///         `MARKET_MANAGER_ROLE` and `FEE_MANAGER_ROLE` on the facade. Every market-management
///         action on the `weth-wsteth` market, each value a change from the live one.
contract LidoLendMarketManagerActionsFreshFactoryTest is LidoLendScenarioBase {
    uint8 internal constant SET_INSTANT_ACTIVATION = 0;
    uint8 internal constant SET_COLLATERAL_ACTIVATION_CONFIG = 1;
    uint8 internal constant SET_SETTLEMENT_CONFIG = 2;
    uint8 internal constant SET_SUPPLY_CAP = 3;
    uint8 internal constant UNFREEZE_MARKETS = 4;
    uint8 internal constant SET_FEE = 5;

    uint40 internal constant DELAY_PER_SUSPECT = 2 hours;
    uint40 internal constant OTHER_DELAY_PER_SUSPECT = 1 hours;
    uint16 internal constant SLICE_FLOOR_BPS = 200;
    uint16 internal constant OTHER_SLICE_FLOOR_BPS = 100;
    uint256 internal constant FEE = 0.1e18;
    uint256 internal constant OTHER_FEE = 0.05e18;

    address internal instantActivationCaller = makeAddr("instantActivationCaller");

    function setUp() public override {
        super.setUp();

        _deployAndRegisterFactory(
            "LidoLendMarketManagerActions",
            abi.encode(creator, lidoLendOwner),
            abi.encodePacked(
                lidoLendOwner,
                ILidoLendOwner.setInstantActivation.selector,
                lidoLendOwner,
                ILidoLendOwner.setMarketCollateralActivationConfig.selector,
                lidoLendOwner,
                ILidoLendOwner.setMarketSettlementConfig.selector,
                lidoLendOwner,
                ILidoLendOwner.setMarketSupplyCap.selector,
                lidoLendOwner,
                ILidoLendOwner.unfreezeMarket.selector,
                lidoLendOwner,
                ILidoLendOwner.setFee.selector
            )
        );
    }

    // --- actions ---

    function testFork_EnablesThenDisablesInstantActivation() external {
        assertFalse(controller.hasInstantActivation(instantActivationCaller), "caller before");

        _createAndEnact(_instantActivationCallData(true));

        assertTrue(
            controller.hasInstantActivation(instantActivationCaller), "caller after enabling"
        );

        _createAndEnact(_instantActivationCallData(false));

        assertFalse(
            controller.hasInstantActivation(instantActivationCaller), "caller after disabling"
        );
    }

    function testFork_SetsCollateralActivationConfig() external {
        CollateralActivationConfig memory newConfig = _newCollateralActivationConfig();

        _createAndEnact(
            _actionCallData(SET_COLLATERAL_ACTIVATION_CONFIG, abi.encode(MARKET_ID, newConfig))
        );

        assertEq(
            abi.encode(controller.collateralActivationConfig()),
            abi.encode(newConfig),
            "config after enactment"
        );
    }

    function testFork_SetsSettlementConfig() external {
        SettlementConfig memory newConfig = _newSettlementConfig();

        _createAndEnact(_actionCallData(SET_SETTLEMENT_CONFIG, abi.encode(MARKET_ID, newConfig)));

        assertEq(
            abi.encode(controller.settlementConfig()),
            abi.encode(newConfig),
            "config after enactment"
        );
    }

    function testFork_SetsSupplyCap() external {
        uint256 newCap = controller.supplyCap() + 1;

        _createAndEnact(_supplyCapCallData(newCap));

        assertEq(controller.supplyCap(), newCap, "supply cap after enactment");
    }

    function testFork_UnfreezesMarket() external {
        _freeze();

        _createAndEnact(_unfreezeCallData());

        assertFalse(controller.isFrozen(), "frozen after enactment");
    }

    /// @dev The market is unfrozen outside the motion while it waits: the unfreeze is a no-op that
    ///      still goes through
    function testFork_UnfreezesMarketUnfrozenBeforeEnactment() external {
        _freeze();

        bytes memory callData = _unfreezeCallData();
        uint256 motionId = _createMotion(callData);

        vm.prank(evmScriptExecutor);
        lidoLendOwner.unfreezeMarket(MARKET_ID);

        assertFalse(controller.isFrozen(), "setup: unfrozen");

        _enactMotion(motionId, callData);

        assertFalse(controller.isFrozen(), "frozen after enactment");
    }

    function testFork_SetsFee() external {
        uint256 newFee = _newFee();

        _createAndEnact(_feeCallData(newFee));

        assertEq(core.market(MARKET_ID).fee, newFee, "fee after enactment");
    }

    // --- state changes between creation and enactment ---

    /// @dev The caller is enabled outside the motion while it waits: the factory's re-check at
    ///      enactment rejects the stale change
    function testFork_RevertWhen_InstantActivationSetBeforeEnactment() external {
        bytes memory callData = _instantActivationCallData(true);
        uint256 motionId = _createMotion(callData);

        vm.prank(evmScriptExecutor);
        lidoLendOwner.setInstantActivation(MARKET_ID, instantActivationCaller, true);

        _expectEnactRevert(motionId, callData, "SAME_INSTANT_ACTIVATION_STATUS");
    }

    /// @dev The fee is set to the motion's value outside it while it waits: the factory's re-check
    ///      at enactment rejects the stale change
    function testFork_RevertWhen_FeeSetBeforeEnactment() external {
        uint256 newFee = _newFee();
        bytes memory callData = _feeCallData(newFee);
        uint256 motionId = _createMotion(callData);

        vm.prank(evmScriptExecutor);
        lidoLendOwner.setFee(marketParams, newFee);

        _expectEnactRevert(motionId, callData, "FEE_ALREADY_SET");
    }

    /// @dev The config is set to the motion's value outside it while it waits: the factory's
    ///      re-check at enactment rejects the stale change
    function testFork_RevertWhen_SettlementConfigSetBeforeEnactment() external {
        SettlementConfig memory newConfig = _newSettlementConfig();
        bytes memory callData =
            _actionCallData(SET_SETTLEMENT_CONFIG, abi.encode(MARKET_ID, newConfig));
        uint256 motionId = _createMotion(callData);

        vm.prank(evmScriptExecutor);
        lidoLendOwner.setMarketSettlementConfig(MARKET_ID, newConfig);

        _expectEnactRevert(motionId, callData, "SAME_CONFIG");
    }

    // --- creation negatives against the live market ---

    function testFork_RevertWhen_FeeAlreadySet() external {
        bytes memory callData = _feeCallData(core.market(MARKET_ID).fee);

        vm.prank(creator);
        vm.expectRevert("FEE_ALREADY_SET");
        easyTrack.createMotion(evmScriptFactory, callData);
    }

    function testFork_RevertWhen_CollateralActivationConfigUnchanged() external {
        bytes memory callData = _actionCallData(
            SET_COLLATERAL_ACTIVATION_CONFIG,
            abi.encode(MARKET_ID, controller.collateralActivationConfig())
        );

        vm.prank(creator);
        vm.expectRevert("SAME_CONFIG");
        easyTrack.createMotion(evmScriptFactory, callData);
    }

    function testFork_RevertWhen_MarketNotFound() external {
        bytes32[] memory marketIds = new bytes32[](2);
        marketIds[0] = MARKET_ID;
        marketIds[1] = bytes32(uint256(1));

        vm.prank(creator);
        vm.expectRevert("MARKET_NOT_FOUND");
        easyTrack.createMotion(
            evmScriptFactory, _actionCallData(UNFREEZE_MARKETS, abi.encode(marketIds))
        );
    }

    /// @dev Registered with the facade's settlement-config call only: the supply-cap script it
    ///      builds is not permitted
    function testFork_RevertWhen_PermissionsNameAnotherCall() external {
        _replaceFactoryPermissions(
            abi.encodePacked(lidoLendOwner, ILidoLendOwner.setMarketSettlementConfig.selector)
        );

        uint256 capBefore = controller.supplyCap();

        vm.prank(creator);
        vm.expectRevert("HAS_NO_PERMISSIONS");
        easyTrack.createMotion(evmScriptFactory, _supplyCapCallData(capBefore + 1));
    }

    // --- helpers ---

    /// @dev Freeze the market as the RiskStewardDashboard, its FREEZER_ROLE holder, a
    ///      precondition only
    function _freeze() private {
        vm.prank(address(dashboard));
        controller.freeze();

        assertTrue(controller.isFrozen(), "setup: frozen");
    }

    function _newFee() private view returns (uint256) {
        return core.market(MARKET_ID).fee != FEE ? FEE : OTHER_FEE;
    }

    /// @dev The live config with another delay per suspect
    function _newCollateralActivationConfig()
        private
        view
        returns (CollateralActivationConfig memory newConfig)
    {
        newConfig = controller.collateralActivationConfig();
        newConfig.delayPerSuspect = newConfig.delayPerSuspect != DELAY_PER_SUSPECT
            ? DELAY_PER_SUSPECT
            : OTHER_DELAY_PER_SUSPECT;
    }

    /// @dev The live config with another slice floor
    function _newSettlementConfig() private view returns (SettlementConfig memory newConfig) {
        newConfig = controller.settlementConfig();
        newConfig.sliceFloorBps =
            newConfig.sliceFloorBps != SLICE_FLOOR_BPS ? SLICE_FLOOR_BPS : OTHER_SLICE_FLOOR_BPS;
    }

    function _instantActivationCallData(bool enabled) private view returns (bytes memory) {
        return _actionCallData(
            SET_INSTANT_ACTIVATION, abi.encode(MARKET_ID, instantActivationCaller, enabled)
        );
    }

    function _supplyCapCallData(uint256 cap) private pure returns (bytes memory) {
        return _actionCallData(SET_SUPPLY_CAP, abi.encode(MARKET_ID, cap));
    }

    function _unfreezeCallData() private pure returns (bytes memory) {
        bytes32[] memory marketIds = new bytes32[](1);
        marketIds[0] = MARKET_ID;

        return _actionCallData(UNFREEZE_MARKETS, abi.encode(marketIds));
    }

    function _feeCallData(uint256 fee) private pure returns (bytes memory) {
        return _actionCallData(SET_FEE, abi.encode(MARKET_ID, fee));
    }
}
