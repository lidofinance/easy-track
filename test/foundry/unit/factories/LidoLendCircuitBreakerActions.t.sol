// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.6;

import {Test} from "forge-std/Test.sol";
import {
    LidoLendCircuitBreakerActions
} from "contracts/EVMScriptFactories/lidoLendFactories/LidoLendCircuitBreakerActions.sol";
import {CircuitBreakerStub} from "contracts/test/CircuitBreakerStub.sol";
import {LidoLendCoreStub} from "contracts/test/LidoLendCoreStub.sol";
import {LidoLendMarketControllerStub} from "contracts/test/LidoLendMarketControllerStub.sol";
import {EVMScripts} from "test/foundry/unit/helpers/EVMScripts.sol";

contract LidoLendCircuitBreakerActionsTest is Test {
    bytes32 internal constant MARKET_ID = bytes32(uint256(1));
    bytes32 internal constant UNKNOWN_MARKET_ID = bytes32(uint256(2));
    uint256 internal constant MIN_PAUSE_DURATION = 3 days;
    uint256 internal constant MAX_PAUSE_DURATION = 30 days;
    uint256 internal constant PAUSE_DURATION = 7 days;
    uint256 internal constant MIN_HEARTBEAT_INTERVAL = 30 days;
    uint256 internal constant MAX_HEARTBEAT_INTERVAL = 1095 days;
    uint256 internal constant HEARTBEAT_INTERVAL = 60 days;

    address internal owner = makeAddr("owner");
    address internal stranger = makeAddr("stranger");
    address internal pauser = makeAddr("pauser");

    CircuitBreakerStub internal circuitBreakerStub;
    LidoLendCoreStub internal coreStub;
    LidoLendMarketControllerStub internal controllerStub;
    LidoLendCircuitBreakerActions internal factory;

    function setUp() public {
        circuitBreakerStub = new CircuitBreakerStub(owner);
        controllerStub = new LidoLendMarketControllerStub();
        coreStub = new LidoLendCoreStub();
        coreStub.setMarketController(MARKET_ID, address(controllerStub));
        factory = new LidoLendCircuitBreakerActions(
            owner, address(coreStub), address(circuitBreakerStub)
        );

        vm.label(address(circuitBreakerStub), "circuitBreakerStub");
        vm.label(address(controllerStub), "controllerStub");
        vm.label(address(coreStub), "coreStub");
        vm.label(address(factory), "lidoLendCircuitBreakerActions");
    }

    function test_SetsInitialState() external view {
        assertEq(factory.trustedCaller(), owner, "trustedCaller");
        assertEq(factory.lidoLend(), address(coreStub), "lidoLend");
        assertEq(factory.circuitBreaker(), address(circuitBreakerStub), "circuitBreaker");
    }

    function test_RevertWhen_TrustedCallerIsZero() external {
        vm.expectRevert("TRUSTED_CALLER_IS_ZERO_ADDRESS");
        new LidoLendCircuitBreakerActions(
            address(0), address(coreStub), address(circuitBreakerStub)
        );
    }

    function test_RevertWhen_CreateEVMScriptCalledByStranger() external {
        vm.expectRevert("CALLER_IS_FORBIDDEN");
        factory.createEVMScript(stranger, _registerPauserCallData(MARKET_ID, pauser));
    }

    // RegisterPauser

    function test_CreatesRegisterPauserEVMScript() external {
        _grantPauserRoleToCircuitBreaker();

        bytes memory evmScript =
            factory.createEVMScript(owner, _registerPauserCallData(MARKET_ID, pauser));

        assertEq(evmScript, _registerPauserScript(pauser), "evmScript");
    }

    function test_CreatesUnregisterPauserEVMScriptWithoutPauserRole() external view {
        // a zero pauser unregisters, so the PAUSER_ROLE check is skipped
        bytes memory evmScript =
            factory.createEVMScript(owner, _registerPauserCallData(MARKET_ID, address(0)));

        assertEq(evmScript, _registerPauserScript(address(0)), "evmScript");
    }

    function test_RevertWhen_RegisterPauserMarketIsNotFound() external {
        _grantPauserRoleToCircuitBreaker();

        vm.expectRevert("MARKET_NOT_FOUND");
        factory.createEVMScript(owner, _registerPauserCallData(UNKNOWN_MARKET_ID, pauser));
    }

    function test_RevertWhen_UnregisterPauserMarketIsNotFound() external {
        vm.expectRevert("MARKET_NOT_FOUND");
        factory.createEVMScript(owner, _registerPauserCallData(UNKNOWN_MARKET_ID, address(0)));
    }

    function test_RevertWhen_CircuitBreakerIsNotPauser() external {
        vm.expectRevert("CIRCUIT_BREAKER_NOT_PAUSER");
        factory.createEVMScript(owner, _registerPauserCallData(MARKET_ID, pauser));
    }

    function test_RevertWhen_PauserRoleIsRevokedAfterCreation() external {
        _grantPauserRoleToCircuitBreaker();
        bytes memory callData = _registerPauserCallData(MARKET_ID, pauser);
        assertEq(factory.createEVMScript(owner, callData), _registerPauserScript(pauser));

        controllerStub.revokeRole(controllerStub.PAUSER_ROLE(), address(circuitBreakerStub));

        vm.expectRevert("CIRCUIT_BREAKER_NOT_PAUSER");
        factory.createEVMScript(owner, callData);
    }

    // SetPauseDuration

    function test_CreatesSetPauseDurationEVMScript() external view {
        _assertConfigScript(
            LidoLendCircuitBreakerActions.Action.SetPauseDuration,
            CircuitBreakerStub.setPauseDuration.selector,
            PAUSE_DURATION
        );
    }

    function test_AcceptsPauseDurationBounds() external view {
        _assertConfigScript(
            LidoLendCircuitBreakerActions.Action.SetPauseDuration,
            CircuitBreakerStub.setPauseDuration.selector,
            MIN_PAUSE_DURATION
        );
        _assertConfigScript(
            LidoLendCircuitBreakerActions.Action.SetPauseDuration,
            CircuitBreakerStub.setPauseDuration.selector,
            MAX_PAUSE_DURATION
        );
    }

    function test_RevertWhen_PauseDurationIsBelowMin() external {
        vm.expectRevert("PAUSE_DURATION_OUT_OF_RANGE");
        factory.createEVMScript(
            owner,
            _configCallData(
                LidoLendCircuitBreakerActions.Action.SetPauseDuration, MIN_PAUSE_DURATION - 1
            )
        );
    }

    function test_RevertWhen_PauseDurationIsAboveMax() external {
        vm.expectRevert("PAUSE_DURATION_OUT_OF_RANGE");
        factory.createEVMScript(
            owner,
            _configCallData(
                LidoLendCircuitBreakerActions.Action.SetPauseDuration, MAX_PAUSE_DURATION + 1
            )
        );
    }

    function test_RevertWhen_PauseDurationIsZero() external {
        vm.expectRevert("PAUSE_DURATION_OUT_OF_RANGE");
        factory.createEVMScript(
            owner, _configCallData(LidoLendCircuitBreakerActions.Action.SetPauseDuration, 0)
        );
    }

    // SetHeartbeatInterval

    function test_CreatesSetHeartbeatIntervalEVMScript() external view {
        _assertConfigScript(
            LidoLendCircuitBreakerActions.Action.SetHeartbeatInterval,
            CircuitBreakerStub.setHeartbeatInterval.selector,
            HEARTBEAT_INTERVAL
        );
    }

    function test_AcceptsHeartbeatIntervalBounds() external view {
        _assertConfigScript(
            LidoLendCircuitBreakerActions.Action.SetHeartbeatInterval,
            CircuitBreakerStub.setHeartbeatInterval.selector,
            MIN_HEARTBEAT_INTERVAL
        );
        _assertConfigScript(
            LidoLendCircuitBreakerActions.Action.SetHeartbeatInterval,
            CircuitBreakerStub.setHeartbeatInterval.selector,
            MAX_HEARTBEAT_INTERVAL
        );
    }

    function test_RevertWhen_HeartbeatIntervalIsBelowMin() external {
        vm.expectRevert("HEARTBEAT_INTERVAL_OUT_OF_RANGE");
        factory.createEVMScript(
            owner,
            _configCallData(
                LidoLendCircuitBreakerActions.Action.SetHeartbeatInterval,
                MIN_HEARTBEAT_INTERVAL - 1
            )
        );
    }

    function test_RevertWhen_HeartbeatIntervalIsAboveMax() external {
        vm.expectRevert("HEARTBEAT_INTERVAL_OUT_OF_RANGE");
        factory.createEVMScript(
            owner,
            _configCallData(
                LidoLendCircuitBreakerActions.Action.SetHeartbeatInterval,
                MAX_HEARTBEAT_INTERVAL + 1
            )
        );
    }

    // Envelope

    function test_RevertWhen_ActionIsOutOfRange() external {
        // the enum decoder rejects the ordinal before the INVALID_ACTION fallback is reached
        vm.expectRevert(bytes(""));
        factory.createEVMScript(owner, abi.encode(uint8(3), abi.encode(PAUSE_DURATION)));

        vm.expectRevert(bytes(""));
        factory.createEVMScript(owner, abi.encode(uint8(255), bytes("")));
    }

    function test_RevertWhen_CallDataIsMalformed() external {
        vm.expectRevert(bytes(""));
        factory.createEVMScript(owner, hex"000000");
    }

    function test_RevertWhen_PayloadIsMalformed() external {
        for (uint8 action; action <= 2; ++action) {
            vm.expectRevert(bytes(""));
            factory.createEVMScript(owner, abi.encode(action, hex"000000"));
        }
    }

    function test_DecodesRegisterPauserCallData() external view {
        (LidoLendCircuitBreakerActions.Action action, bytes memory payload) =
            factory.decodeEVMScriptCallData(_registerPauserCallData(MARKET_ID, pauser));
        (bytes32 marketId, address decodedPauser) = factory.decodeRegisterPauserPayload(payload);

        assertEq(
            uint8(action), uint8(LidoLendCircuitBreakerActions.Action.RegisterPauser), "action"
        );
        assertEq(marketId, MARKET_ID, "marketId");
        assertEq(decodedPauser, pauser, "pauser");
    }

    function test_DecodesConfigValueCallData() external view {
        (LidoLendCircuitBreakerActions.Action action, bytes memory payload) = factory.decodeEVMScriptCallData(
            _configCallData(
                LidoLendCircuitBreakerActions.Action.SetHeartbeatInterval, HEARTBEAT_INTERVAL
            )
        );

        assertEq(
            uint8(action),
            uint8(LidoLendCircuitBreakerActions.Action.SetHeartbeatInterval),
            "action"
        );
        assertEq(factory.decodeConfigValuePayload(payload), HEARTBEAT_INTERVAL, "value");
    }

    function test_RevertWhen_DecodingMalformedCallData() external {
        vm.expectRevert(bytes(""));
        factory.decodeEVMScriptCallData(hex"000000");

        vm.expectRevert(bytes(""));
        factory.decodeEVMScriptCallData(abi.encode(uint8(3), bytes("")));

        vm.expectRevert(bytes(""));
        factory.decodeRegisterPauserPayload(hex"000000");

        vm.expectRevert(bytes(""));
        factory.decodeConfigValuePayload(hex"000000");
    }

    function _grantPauserRoleToCircuitBreaker() private {
        controllerStub.grantRole(controllerStub.PAUSER_ROLE(), address(circuitBreakerStub));
    }

    function _assertConfigScript(
        LidoLendCircuitBreakerActions.Action action,
        bytes4 selector,
        uint256 value
    ) private view {
        bytes memory evmScript = factory.createEVMScript(owner, _configCallData(action, value));

        assertEq(
            evmScript,
            EVMScripts.encodeCallScript(
                address(circuitBreakerStub), abi.encodeWithSelector(selector, value)
            ),
            "evmScript"
        );
    }

    function _registerPauserCallData(bytes32 marketId, address newPauser)
        private
        pure
        returns (bytes memory)
    {
        return abi.encode(
            LidoLendCircuitBreakerActions.Action.RegisterPauser, abi.encode(marketId, newPauser)
        );
    }

    function _configCallData(LidoLendCircuitBreakerActions.Action action, uint256 value)
        private
        pure
        returns (bytes memory)
    {
        return abi.encode(action, abi.encode(value));
    }

    function _registerPauserScript(address newPauser) private view returns (bytes memory) {
        return EVMScripts.encodeCallScript(
            address(circuitBreakerStub),
            abi.encodeWithSelector(
                CircuitBreakerStub.registerPauser.selector, address(controllerStub), newPauser
            )
        );
    }
}
