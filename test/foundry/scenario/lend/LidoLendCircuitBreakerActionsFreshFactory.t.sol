// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity ^0.8.25;

import {LidoLendScenarioBase} from "test/foundry/helpers/LidoLendScenarioBase.sol";
import {IAccessControlEnumerable} from "test/foundry/interfaces/External.sol";
import {ICircuitBreaker} from "test/foundry/interfaces/LidoLend.sol";

/// @notice A fresh `LidoLendCircuitBreakerActions` from the `forge build` artifacts over the live
///         CircuitBreaker, registered in the deployed Easy Track, whose executor is the breaker's
///         immutable `ADMIN`. Registers, replaces and unregisters the `weth-wsteth` controller's
///         pauser, and sets the pause duration and the heartbeat interval.
contract LidoLendCircuitBreakerActionsFreshFactoryTest is LidoLendScenarioBase {
    uint8 internal constant REGISTER_PAUSER = 0;
    uint8 internal constant SET_PAUSE_DURATION = 1;
    uint8 internal constant SET_HEARTBEAT_INTERVAL = 2;

    address internal pauser = makeAddr("pauser");

    function setUp() public override {
        super.setUp();

        _deployAndRegisterFactory(
            "LidoLendCircuitBreakerActions",
            abi.encode(creator, core, circuitBreaker),
            abi.encodePacked(
                circuitBreaker,
                ICircuitBreaker.registerPauser.selector,
                circuitBreaker,
                ICircuitBreaker.setPauseDuration.selector,
                circuitBreaker,
                ICircuitBreaker.setHeartbeatInterval.selector
            )
        );
    }

    /// @dev Replaces the live pauser, then unregisters the new one
    function testFork_RegistersThenUnregistersPauser() external {
        address pauserBefore = circuitBreaker.getPauser(address(controller));
        assertNotEq(pauserBefore, pauser, "pauser before");

        _createAndEnact(_registerPauserCallData(pauser));

        assertEq(circuitBreaker.getPauser(address(controller)), pauser, "pauser after registration");

        _createAndEnact(_registerPauserCallData(address(0)));

        assertEq(circuitBreaker.getPauser(address(controller)), address(0), "pauser after removal");
    }

    /// @dev The first registration, on a controller without a pauser
    function testFork_RegistersFirstPauser() external {
        vm.prank(evmScriptExecutor);
        circuitBreaker.registerPauser(address(controller), address(0));

        assertEq(circuitBreaker.getPauser(address(controller)), address(0), "setup: no pauser");

        _createAndEnact(_registerPauserCallData(pauser));

        assertEq(circuitBreaker.getPauser(address(controller)), pauser, "pauser after registration");
    }

    /// @dev The controller revokes the breaker's PAUSER_ROLE while the motion waits: the factory's
    ///      re-check at enactment rejects a pauser that could not pause
    function testFork_RevertWhen_BreakerLosesPauserRoleBeforeEnactment() external {
        bytes memory callData = _registerPauserCallData(pauser);
        uint256 motionId = _createMotion(callData);

        _revokeBreakerPauserRole();

        _expectEnactRevert(motionId, callData, "CIRCUIT_BREAKER_NOT_PAUSER");
    }

    /// @dev Unregistering needs no PAUSER_ROLE: it still goes through after the revocation
    function testFork_UnregistersPauserWithoutPauserRole() external {
        _revokeBreakerPauserRole();

        _createAndEnact(_registerPauserCallData(address(0)));

        assertEq(circuitBreaker.getPauser(address(controller)), address(0), "pauser after removal");
    }

    function testFork_SetsPauseDuration() external {
        uint256 current = circuitBreaker.pauseDuration();
        uint256 minimum = circuitBreaker.MIN_PAUSE_DURATION();
        uint256 newValue = current != minimum ? minimum : circuitBreaker.MAX_PAUSE_DURATION();

        _createAndEnact(_actionCallData(SET_PAUSE_DURATION, abi.encode(newValue)));

        assertEq(circuitBreaker.pauseDuration(), newValue, "pause duration after enactment");
    }

    function testFork_SetsHeartbeatInterval() external {
        uint256 current = circuitBreaker.heartbeatInterval();
        uint256 minimum = circuitBreaker.MIN_HEARTBEAT_INTERVAL();
        uint256 newValue = current != minimum ? minimum : circuitBreaker.MAX_HEARTBEAT_INTERVAL();

        _createAndEnact(_actionCallData(SET_HEARTBEAT_INTERVAL, abi.encode(newValue)));

        assertEq(circuitBreaker.heartbeatInterval(), newValue, "heartbeat interval after enactment");
    }

    function testFork_RevertWhen_PauseDurationOutOfRange() external {
        bytes memory callData = _actionCallData(
            SET_PAUSE_DURATION, abi.encode(circuitBreaker.MAX_PAUSE_DURATION() + 1)
        );

        vm.prank(creator);
        vm.expectRevert("PAUSE_DURATION_OUT_OF_RANGE");
        easyTrack.createMotion(evmScriptFactory, callData);
    }

    function testFork_RevertWhen_HeartbeatIntervalOutOfRange() external {
        bytes memory callData = _actionCallData(
            SET_HEARTBEAT_INTERVAL, abi.encode(circuitBreaker.MIN_HEARTBEAT_INTERVAL() - 1)
        );

        vm.prank(creator);
        vm.expectRevert("HEARTBEAT_INTERVAL_OUT_OF_RANGE");
        easyTrack.createMotion(evmScriptFactory, callData);
    }

    function _registerPauserCallData(address newPauser) private pure returns (bytes memory) {
        return _actionCallData(REGISTER_PAUSER, abi.encode(MARKET_ID, newPauser));
    }

    /// @dev Revoke the breaker's PAUSER_ROLE on the controller as the controller's admin
    function _revokeBreakerPauserRole() private {
        IAccessControlEnumerable accessControl = IAccessControlEnumerable(address(controller));
        bytes32 role = controller.PAUSER_ROLE();
        address admin = accessControl.getRoleMember(accessControl.getRoleAdmin(role), 0);

        vm.prank(admin);
        accessControl.revokeRole(role, address(circuitBreaker));

        assertFalse(accessControl.hasRole(role, address(circuitBreaker)), "setup: role revoked");
    }
}
