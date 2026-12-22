// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.6;

import {Test} from "forge-std/Test.sol";
import {
    LidoLendRiskStewardActions
} from "contracts/EVMScriptFactories/lidoLendFactories/LidoLendRiskStewardActions.sol";
import {RiskStewardDashboardStub} from "contracts/test/RiskStewardDashboardStub.sol";
import {EVMScripts} from "test/foundry/unit/helpers/EVMScripts.sol";

contract LidoLendRiskStewardActionsTest is Test {
    bytes32 internal constant MARKET_ID = bytes32(uint256(1));
    bytes32 internal constant UNKNOWN_MARKET_ID = bytes32(uint256(2));

    address internal owner = makeAddr("owner");
    address internal stranger = makeAddr("stranger");
    address internal steward = makeAddr("steward");

    RiskStewardDashboardStub internal dashboardStub;
    LidoLendRiskStewardActions internal factory;

    function setUp() public {
        dashboardStub = new RiskStewardDashboardStub();
        factory = new LidoLendRiskStewardActions(owner, address(dashboardStub));

        vm.label(address(dashboardStub), "dashboardStub");
        vm.label(address(factory), "lidoLendRiskStewardActions");
    }

    function test_SetsInitialState() external view {
        assertEq(factory.trustedCaller(), owner, "trustedCaller");
        assertEq(factory.riskStewardDashboard(), address(dashboardStub), "riskStewardDashboard");
    }

    function test_RevertWhen_TrustedCallerIsZero() external {
        vm.expectRevert("TRUSTED_CALLER_IS_ZERO_ADDRESS");
        new LidoLendRiskStewardActions(address(0), address(dashboardStub));
    }

    function test_RevertWhen_CreateEVMScriptCalledByStranger() external {
        vm.expectRevert("CALLER_IS_FORBIDDEN");
        factory.createEVMScript(
            stranger,
            _callData(LidoLendRiskStewardActions.Action.AddRiskSteward, MARKET_ID, steward)
        );
    }

    // AddRiskSteward

    function test_CreatesAddRiskStewardEVMScript() external view {
        bytes memory evmScript = factory.createEVMScript(
            owner, _callData(LidoLendRiskStewardActions.Action.AddRiskSteward, MARKET_ID, steward)
        );

        assertEq(
            evmScript,
            _script(RiskStewardDashboardStub.addMarketSteward.selector, MARKET_ID, steward),
            "evmScript"
        );
    }

    function test_CreatesAddRiskStewardEVMScriptBeforeMarketActivation() external view {
        bytes memory evmScript = factory.createEVMScript(
            owner,
            _callData(LidoLendRiskStewardActions.Action.AddRiskSteward, UNKNOWN_MARKET_ID, steward)
        );

        assertEq(
            evmScript,
            _script(RiskStewardDashboardStub.addMarketSteward.selector, UNKNOWN_MARKET_ID, steward),
            "evmScript"
        );
    }

    function test_RevertWhen_AddedStewardIsZero() external {
        vm.expectRevert("ZERO_STEWARD");
        factory.createEVMScript(
            owner,
            _callData(LidoLendRiskStewardActions.Action.AddRiskSteward, MARKET_ID, address(0))
        );
    }

    function test_RevertWhen_StewardIsAlreadyAdded() external {
        dashboardStub.setMarketSteward(MARKET_ID, steward, true);

        vm.expectRevert("STEWARD_ALREADY_ADDED");
        factory.createEVMScript(
            owner, _callData(LidoLendRiskStewardActions.Action.AddRiskSteward, MARKET_ID, steward)
        );
    }

    function test_AddsStewardAlreadyAddedToAnotherMarket() external {
        dashboardStub.setMarketSteward(UNKNOWN_MARKET_ID, steward, true);

        bytes memory evmScript = factory.createEVMScript(
            owner, _callData(LidoLendRiskStewardActions.Action.AddRiskSteward, MARKET_ID, steward)
        );

        assertEq(
            evmScript,
            _script(RiskStewardDashboardStub.addMarketSteward.selector, MARKET_ID, steward),
            "evmScript"
        );
    }

    // RemoveRiskSteward

    function test_CreatesRemoveRiskStewardEVMScript() external {
        dashboardStub.setMarketSteward(MARKET_ID, steward, true);

        bytes memory evmScript = factory.createEVMScript(
            owner,
            _callData(LidoLendRiskStewardActions.Action.RemoveRiskSteward, MARKET_ID, steward)
        );

        assertEq(
            evmScript,
            _script(RiskStewardDashboardStub.removeMarketSteward.selector, MARKET_ID, steward),
            "evmScript"
        );
    }

    function test_CreatesRemoveRiskStewardEVMScriptBeforeMarketActivation() external {
        dashboardStub.setMarketSteward(UNKNOWN_MARKET_ID, steward, true);

        bytes memory evmScript = factory.createEVMScript(
            owner,
            _callData(
                LidoLendRiskStewardActions.Action.RemoveRiskSteward, UNKNOWN_MARKET_ID, steward
            )
        );

        assertEq(
            evmScript,
            _script(
                RiskStewardDashboardStub.removeMarketSteward.selector, UNKNOWN_MARKET_ID, steward
            ),
            "evmScript"
        );
    }

    function test_RevertWhen_RemovedStewardIsNotFound() external {
        vm.expectRevert("STEWARD_NOT_FOUND");
        factory.createEVMScript(
            owner,
            _callData(LidoLendRiskStewardActions.Action.RemoveRiskSteward, MARKET_ID, steward)
        );
    }

    function test_RevertWhen_RemovedStewardIsZero() external {
        vm.expectRevert("STEWARD_NOT_FOUND");
        factory.createEVMScript(
            owner,
            _callData(LidoLendRiskStewardActions.Action.RemoveRiskSteward, MARKET_ID, address(0))
        );
    }

    function test_RevertWhen_RemovedStewardWasRemovedAfterCreation() external {
        dashboardStub.setMarketSteward(MARKET_ID, steward, true);
        bytes memory callData =
            _callData(LidoLendRiskStewardActions.Action.RemoveRiskSteward, MARKET_ID, steward);
        factory.createEVMScript(owner, callData);

        dashboardStub.setMarketSteward(MARKET_ID, steward, false);

        vm.expectRevert("STEWARD_NOT_FOUND");
        factory.createEVMScript(owner, callData);
    }

    // Envelope

    function test_RevertWhen_ActionIsOutOfRange() external {
        // the enum decoder rejects the ordinal before the INVALID_ACTION fallback is reached
        vm.expectRevert(bytes(""));
        factory.createEVMScript(owner, abi.encode(uint8(2), abi.encode(MARKET_ID, steward)));

        vm.expectRevert(bytes(""));
        factory.createEVMScript(owner, abi.encode(uint8(255), bytes("")));
    }

    function test_RevertWhen_CallDataIsMalformed() external {
        vm.expectRevert(bytes(""));
        factory.createEVMScript(owner, hex"000000");
    }

    function test_RevertWhen_PayloadIsMalformed() external {
        vm.expectRevert(bytes(""));
        factory.createEVMScript(
            owner, abi.encode(LidoLendRiskStewardActions.Action.AddRiskSteward, hex"000000")
        );

        vm.expectRevert(bytes(""));
        factory.createEVMScript(
            owner, abi.encode(LidoLendRiskStewardActions.Action.RemoveRiskSteward, bytes(""))
        );
    }

    function test_DecodesEVMScriptCallData() external view {
        (LidoLendRiskStewardActions.Action action, bytes memory payload) = factory.decodeEVMScriptCallData(
            _callData(LidoLendRiskStewardActions.Action.RemoveRiskSteward, MARKET_ID, steward)
        );
        (bytes32 marketId, address decodedSteward) = factory.decodeRiskStewardPayload(payload);

        assertEq(
            uint8(action), uint8(LidoLendRiskStewardActions.Action.RemoveRiskSteward), "action"
        );
        assertEq(marketId, MARKET_ID, "marketId");
        assertEq(decodedSteward, steward, "steward");
    }

    function test_RevertWhen_DecodingMalformedCallData() external {
        vm.expectRevert(bytes(""));
        factory.decodeEVMScriptCallData(hex"000000");

        vm.expectRevert(bytes(""));
        factory.decodeEVMScriptCallData(abi.encode(uint8(2), bytes("")));

        vm.expectRevert(bytes(""));
        factory.decodeRiskStewardPayload(hex"000000");
    }

    function _callData(LidoLendRiskStewardActions.Action action, bytes32 marketId, address account)
        private
        pure
        returns (bytes memory)
    {
        return abi.encode(action, abi.encode(marketId, account));
    }

    function _script(bytes4 selector, bytes32 marketId, address account)
        private
        view
        returns (bytes memory)
    {
        return EVMScripts.encodeCallScript(
            address(dashboardStub), abi.encodeWithSelector(selector, marketId, account)
        );
    }
}
