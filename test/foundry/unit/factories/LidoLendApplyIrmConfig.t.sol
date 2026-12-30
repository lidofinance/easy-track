// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.6;

import {Test} from "forge-std/Test.sol";
import {
    LidoLendApplyIrmConfig
} from "contracts/EVMScriptFactories/lidoLendFactories/LidoLendApplyIrmConfig.sol";
import {MarketParams} from "contracts/interfaces/ILidoLend.sol";
import {AdaptiveCurveConfigStub} from "contracts/test/AdaptiveCurveConfigStub.sol";
import {AdaptiveCurveIrmStub} from "contracts/test/AdaptiveCurveIrmStub.sol";
import {IrmRouterStub} from "contracts/test/IrmRouterStub.sol";
import {LidoLendCoreStub} from "contracts/test/LidoLendCoreStub.sol";
import {LidoLendMarketControllerStub} from "contracts/test/LidoLendMarketControllerStub.sol";
import {Arrays} from "test/foundry/unit/helpers/Arrays.sol";
import {EVMScripts} from "test/foundry/unit/helpers/EVMScripts.sol";

contract LidoLendApplyIrmConfigTest is Test {
    bytes32 internal constant MARKET_ID = bytes32(uint256(1));
    bytes32 internal constant UNKNOWN_MARKET_ID = bytes32(uint256(2));
    bytes32 internal constant FOREIGN_MARKET_ID = bytes32(uint256(3));
    bytes32 internal constant CONTROLLERLESS_MARKET_ID = bytes32(uint256(4));
    address internal constant IRM_CONFIG = address(uint160(4));

    address internal owner = makeAddr("owner");
    address internal stranger = makeAddr("stranger");

    IrmRouterStub internal routerStub;
    AdaptiveCurveIrmStub internal adaptiveCurveIrmStub;
    LidoLendMarketControllerStub internal controllerStub;
    LidoLendCoreStub internal coreStub;
    LidoLendApplyIrmConfig internal factory;

    MarketParams internal marketParams;

    function setUp() public {
        routerStub = new IrmRouterStub();
        adaptiveCurveIrmStub = new AdaptiveCurveIrmStub();
        controllerStub = new LidoLendMarketControllerStub();
        coreStub = new LidoLendCoreStub();

        marketParams = MarketParams(
            address(uint160(1)),
            address(uint160(2)),
            address(uint160(3)),
            address(routerStub),
            0.8e18
        );
        coreStub.setMarketParams(MARKET_ID, _toCoreParams(marketParams));
        coreStub.setMarketController(MARKET_ID, address(controllerStub));
        routerStub.setMarketCurve(MARKET_ID, address(adaptiveCurveIrmStub));

        factory = new LidoLendApplyIrmConfig(
            owner, address(coreStub), address(routerStub), address(adaptiveCurveIrmStub)
        );

        vm.label(address(routerStub), "routerStub");
        vm.label(address(adaptiveCurveIrmStub), "adaptiveCurveIrmStub");
        vm.label(address(controllerStub), "controllerStub");
        vm.label(address(coreStub), "coreStub");
        vm.label(address(factory), "lidoLendApplyIrmConfig");
    }

    function test_SetsInitialState() external view {
        assertEq(factory.trustedCaller(), owner, "trustedCaller");
        assertEq(factory.lidoLend(), address(coreStub), "lidoLend");
        assertEq(factory.irmRouter(), address(routerStub), "irmRouter");
        assertEq(factory.configurableIrm(), address(adaptiveCurveIrmStub), "configurableIrm");
    }

    function test_RevertWhen_TrustedCallerIsZero() external {
        vm.expectRevert("TRUSTED_CALLER_IS_ZERO_ADDRESS");
        new LidoLendApplyIrmConfig(
            address(0), address(coreStub), address(routerStub), address(adaptiveCurveIrmStub)
        );
    }

    function test_RevertWhen_CreateEVMScriptCalledByStranger() external {
        vm.expectRevert("CALLER_IS_FORBIDDEN");
        factory.createEVMScript(stranger, abi.encode(MARKET_ID, IRM_CONFIG));
    }

    function test_CreatesEVMScript() external view {
        bytes memory evmScript = factory.createEVMScript(owner, abi.encode(MARKET_ID, IRM_CONFIG));

        assertEq(evmScript, _applyIrmConfigScript(IRM_CONFIG), "evmScript");
    }

    function test_CreatesEVMScriptWithNoncanonicalIrmConfig() external {
        AdaptiveCurveConfigStub noncanonicalConfig = new AdaptiveCurveConfigStub(
            AdaptiveCurveConfigStub.AdaptiveCurveParams(
                4e18, 1585489599188, 0.9e18, 634195839, 31709791, 63419583967, 0
            )
        );

        bytes memory evmScript =
            factory.createEVMScript(owner, abi.encode(MARKET_ID, address(noncanonicalConfig)));

        assertEq(evmScript, _applyIrmConfigScript(address(noncanonicalConfig)), "evmScript");
    }

    function test_RevertWhen_IrmConfigIsZero() external {
        vm.expectRevert("ZERO_IRM_CONFIG");
        factory.createEVMScript(owner, abi.encode(MARKET_ID, address(0)));
    }

    function test_RevertWhen_MarketIsNotFound() external {
        vm.expectRevert("MARKET_NOT_FOUND");
        factory.createEVMScript(owner, abi.encode(UNKNOWN_MARKET_ID, IRM_CONFIG));
    }

    function test_RevertWhen_MarketIrmIsNotRouter() external {
        MarketParams memory foreignParams = marketParams;
        foreignParams.irm = address(new IrmRouterStub());
        coreStub.setMarketParams(FOREIGN_MARKET_ID, _toCoreParams(foreignParams));

        vm.expectRevert("IRM_NOT_ROUTER");
        factory.createEVMScript(owner, abi.encode(FOREIGN_MARKET_ID, IRM_CONFIG));
    }

    function test_RevertWhen_RoutedIrmIsNotActive() external {
        routerStub.setMarketCurve(MARKET_ID, stranger);

        vm.expectRevert("IRM_NOT_ACTIVE");
        factory.createEVMScript(owner, abi.encode(MARKET_ID, IRM_CONFIG));
    }

    function test_RevertWhen_MarketIsUnrouted() external {
        routerStub.setMarketCurve(MARKET_ID, address(0));

        vm.expectRevert("IRM_NOT_ACTIVE");
        factory.createEVMScript(owner, abi.encode(MARKET_ID, IRM_CONFIG));
    }

    function test_RevertWhen_MarketControllerIsNotFound() external {
        coreStub.setMarketParams(CONTROLLERLESS_MARKET_ID, _toCoreParams(marketParams));
        routerStub.setMarketCurve(CONTROLLERLESS_MARKET_ID, address(adaptiveCurveIrmStub));

        vm.expectRevert("MARKET_NOT_FOUND");
        factory.createEVMScript(owner, abi.encode(CONTROLLERLESS_MARKET_ID, IRM_CONFIG));
    }

    function test_RevertWhen_MarketIsPaused() external {
        controllerStub.setPaused(true);

        vm.expectRevert("MARKET_PAUSED");
        factory.createEVMScript(owner, abi.encode(MARKET_ID, IRM_CONFIG));
    }

    function test_RevertWhen_MarketIsPausedAfterCreation() external {
        bytes memory callData = abi.encode(MARKET_ID, IRM_CONFIG);
        assertEq(factory.createEVMScript(owner, callData), _applyIrmConfigScript(IRM_CONFIG));

        controllerStub.setPaused(true);

        vm.expectRevert("MARKET_PAUSED");
        factory.createEVMScript(owner, callData);
    }

    function test_RevertWhen_CallDataIsMalformed() external {
        vm.expectRevert(bytes(""));
        factory.createEVMScript(owner, hex"000000");
    }

    function test_DecodesEVMScriptCallData() external view {
        (bytes32 marketId, address irmConfig) =
            factory.decodeEVMScriptCallData(abi.encode(MARKET_ID, IRM_CONFIG));

        assertEq(marketId, MARKET_ID, "marketId");
        assertEq(irmConfig, IRM_CONFIG, "irmConfig");
    }

    function test_RevertWhen_DecodingMalformedCallData() external {
        vm.expectRevert(bytes(""));
        factory.decodeEVMScriptCallData(hex"000000");
    }

    function _toCoreParams(MarketParams memory params)
        private
        pure
        returns (LidoLendCoreStub.MarketParams memory)
    {
        return LidoLendCoreStub.MarketParams(
            params.loanToken, params.collateralToken, params.oracle, params.irm, params.lltv
        );
    }

    function _applyIrmConfigScript(address irmConfig) private view returns (bytes memory) {
        address[] memory targets = Arrays.list(address(coreStub), address(adaptiveCurveIrmStub));
        bytes[] memory datas = new bytes[](2);
        datas[0] = abi.encodeWithSelector(LidoLendCoreStub.accrueInterest.selector, marketParams);
        datas[1] = abi.encodeWithSelector(
            AdaptiveCurveIrmStub.applyIrmConfig.selector, marketParams, irmConfig
        );
        return EVMScripts.encodeCallScript(targets, datas);
    }
}
