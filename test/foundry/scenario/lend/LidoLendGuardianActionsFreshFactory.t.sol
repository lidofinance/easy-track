// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity ^0.8.25;

import {LidoLendScenarioBase} from "test/foundry/helpers/LidoLendScenarioBase.sol";
import {IMiniMeToken} from "test/foundry/interfaces/External.sol";
import {ILidoLendOwner} from "test/foundry/interfaces/LidoLend.sol";

/// @notice A fresh `LidoLendGuardianActions` from the `forge build` artifacts over the live
///         LidoLendOwner, registered in the deployed Easy Track, whose executor holds
///         `GUARDIAN_MANAGER_ROLE` on the facade. Every guardian action on the `weth-wsteth`
///         market's GuardianSignals, and the motion lifecycle's negative paths.
contract LidoLendGuardianActionsFreshFactoryTest is LidoLendScenarioBase {
    struct UnbanRequest {
        address account;
        bytes32[] marketIds;
    }

    uint8 internal constant ADD_GUARDIAN = 0;
    uint8 internal constant REMOVE_GUARDIAN = 1;
    uint8 internal constant REPLACE_GUARDIAN = 2;
    uint8 internal constant SET_GUARDIANS_QUORUM = 3;
    uint8 internal constant SET_SUSPECT_WINDOW = 4;
    uint8 internal constant UNBAN_ACCOUNTS = 5;

    uint256 internal constant SUSPECT_WINDOW = 2 hours;
    uint256 internal constant OTHER_SUSPECT_WINDOW = 1 hours;

    address internal guardianA = makeAddr("guardianA");
    address internal guardianB = makeAddr("guardianB");

    function setUp() public override {
        super.setUp();

        _deployAndRegisterFactory(
            "LidoLendGuardianActions",
            abi.encode(creator, lidoLendOwner),
            abi.encodePacked(
                lidoLendOwner,
                ILidoLendOwner.addGuardian.selector,
                lidoLendOwner,
                ILidoLendOwner.setGuardiansQuorum.selector,
                lidoLendOwner,
                ILidoLendOwner.removeGuardian.selector,
                lidoLendOwner,
                ILidoLendOwner.replaceGuardian.selector,
                lidoLendOwner,
                ILidoLendOwner.setGuardiansSuspectWindow.selector,
                lidoLendOwner,
                ILidoLendOwner.unbanGuardianSignals.selector
            )
        );
    }

    // --- actions ---

    function testFork_AddsGuardianWithQuorum() external {
        uint256 countBefore = guardianSignals.getGuardianCount();
        uint256 newQuorum = countBefore + 1;
        assertFalse(guardianSignals.isGuardian(guardianA), "guardian before");

        _createAndEnact(_guardianCallData(ADD_GUARDIAN, guardianA, newQuorum));

        assertTrue(guardianSignals.isGuardian(guardianA), "guardian after enactment");
        assertEq(guardianSignals.getGuardianCount(), countBefore + 1, "count after enactment");
        assertEq(guardianSignals.getQuorum(), newQuorum, "quorum after enactment");
    }

    function testFork_RemovesGuardianWithQuorum() external {
        _addGuardianDirectly(guardianA);

        uint256 countBefore = guardianSignals.getGuardianCount();
        uint256 newQuorum = countBefore - 1;

        _createAndEnact(_guardianCallData(REMOVE_GUARDIAN, guardianA, newQuorum));

        assertFalse(guardianSignals.isGuardian(guardianA), "guardian after enactment");
        assertEq(guardianSignals.getGuardianCount(), countBefore - 1, "count after enactment");
        assertEq(guardianSignals.getQuorum(), newQuorum, "quorum after enactment");
    }

    function testFork_ReplacesGuardian() external {
        _addGuardianDirectly(guardianA);

        uint256 countBefore = guardianSignals.getGuardianCount();
        uint256 quorumBefore = guardianSignals.getQuorum();

        _createAndEnact(
            _actionCallData(REPLACE_GUARDIAN, abi.encode(MARKET_ID, guardianA, guardianB))
        );

        assertFalse(guardianSignals.isGuardian(guardianA), "old guardian after enactment");
        assertTrue(guardianSignals.isGuardian(guardianB), "new guardian after enactment");
        assertEq(guardianSignals.getGuardianCount(), countBefore, "count after enactment");
        assertEq(guardianSignals.getQuorum(), quorumBefore, "quorum after enactment");
    }

    function testFork_SetsGuardiansQuorum() external {
        _addGuardianDirectly(guardianA);

        uint256 newQuorum = guardianSignals.getQuorum() + 1;
        assertLe(newQuorum, guardianSignals.getGuardianCount(), "setup: quorum within count");

        _createAndEnact(_quorumCallData(newQuorum));

        assertEq(guardianSignals.getQuorum(), newQuorum, "quorum after enactment");
    }

    function testFork_SetsSuspectWindow() external {
        uint256 newWindow = _newSuspectWindow();

        _createAndEnact(_suspectWindowCallData(newWindow));

        assertEq(guardianSignals.getSuspectWindow(), newWindow, "suspect window after enactment");
    }

    /// @dev Two accounts banned on the market, one request lifts only the first
    function testFork_UnbansOnlyRequestedAccount() external {
        _grantRole(address(guardianSignals), guardianSignals.ACCESS_LIMITER_ROLE(), address(this));
        guardianSignals.ban(MARKET_ID, guardianA);
        guardianSignals.ban(MARKET_ID, guardianB);

        assertTrue(guardianSignals.isBanned(MARKET_ID, guardianA), "setup: first banned");
        assertTrue(guardianSignals.isBanned(MARKET_ID, guardianB), "setup: second banned");

        bytes32[] memory marketIds = new bytes32[](1);
        marketIds[0] = MARKET_ID;
        UnbanRequest[] memory requests = new UnbanRequest[](1);
        requests[0] = UnbanRequest({account: guardianA, marketIds: marketIds});

        _createAndEnact(_actionCallData(UNBAN_ACCOUNTS, abi.encode(requests)));

        assertFalse(guardianSignals.isBanned(MARKET_ID, guardianA), "first after enactment");
        assertTrue(guardianSignals.isBanned(MARKET_ID, guardianB), "second after enactment");
    }

    // --- state changes between creation and enactment ---

    /// @dev The guardian is added outside the motion while it waits: the factory's re-check at
    ///      enactment rejects it
    function testFork_RevertWhen_GuardianAddedBeforeEnactment() external {
        bytes memory callData =
            _guardianCallData(ADD_GUARDIAN, guardianA, guardianSignals.getGuardianCount() + 1);
        uint256 motionId = _createMotion(callData);

        _addGuardianDirectly(guardianA);

        _expectEnactRevert(motionId, callData, "GUARDIAN_ALREADY_ADDED");
    }

    /// @dev The quorum is set to the motion's value outside it while it waits: the factory's
    ///      re-check at enactment rejects the stale change
    function testFork_RevertWhen_QuorumSetBeforeEnactment() external {
        _addGuardianDirectly(guardianA);

        uint256 newQuorum = guardianSignals.getQuorum() + 1;
        bytes memory callData = _quorumCallData(newQuorum);
        uint256 motionId = _createMotion(callData);

        vm.prank(evmScriptExecutor);
        lidoLendOwner.setGuardiansQuorum(MARKET_ID, newQuorum);

        _expectEnactRevert(motionId, callData, "SAME_QUORUM");
    }

    // --- motion lifecycle negatives ---

    function testFork_RevertWhen_CreatorIsNotTrustedCaller() external {
        vm.prank(stranger);
        vm.expectRevert("CALLER_IS_FORBIDDEN");
        easyTrack.createMotion(evmScriptFactory, _guardianCallData(ADD_GUARDIAN, guardianA, 1));
    }

    function testFork_RevertWhen_FactoryNotRegistered() external {
        address unregistered =
            _deployArtifact("LidoLendGuardianActions", abi.encode(creator, lidoLendOwner));

        vm.prank(creator);
        vm.expectRevert("EVM_SCRIPT_FACTORY_NOT_FOUND");
        easyTrack.createMotion(unregistered, _guardianCallData(ADD_GUARDIAN, guardianA, 1));
    }

    function testFork_RevertWhen_EnactedBeforeMotionDuration() external {
        bytes memory callData = _guardianCallData(ADD_GUARDIAN, guardianA, 1);
        uint256 motionId = _createMotion(callData);

        vm.prank(stranger);
        vm.expectRevert("MOTION_NOT_PASSED");
        easyTrack.enactMotion(motionId, callData);

        assertFalse(guardianSignals.isGuardian(guardianA), "guardian after the attempt");
    }

    function testFork_RevertWhen_EnactedWithOtherGuardian() external {
        uint256 motionId = _createMotion(_guardianCallData(ADD_GUARDIAN, guardianA, 1));

        _expectEnactRevert(
            motionId, _guardianCallData(ADD_GUARDIAN, guardianB, 1), "UNEXPECTED_EVM_SCRIPT"
        );
    }

    /// @dev Another valid action of the same factory does not match the motion's script
    function testFork_RevertWhen_EnactedWithOtherAction() external {
        uint256 motionId = _createMotion(_guardianCallData(ADD_GUARDIAN, guardianA, 1));

        _expectEnactRevert(
            motionId, _suspectWindowCallData(_newSuspectWindow()), "UNEXPECTED_EVM_SCRIPT"
        );
    }

    /// @dev An objection above the threshold rejects the motion, which can no longer be enacted
    function testFork_RevertWhen_MotionRejectedByObjection() external {
        address objector = makeAddr("objector");
        _mintLDO(objector, IMiniMeToken(easyTrack.governanceToken()).totalSupply());

        bytes memory callData = _guardianCallData(ADD_GUARDIAN, guardianA, 1);
        uint256 motionsBefore = easyTrack.getMotions().length;
        uint256 motionId = _createMotion(callData);

        // `IEasyTrack` has no `objectToMotion`
        vm.prank(objector);
        (bool objected,) =
            address(easyTrack).call(abi.encodeWithSignature("objectToMotion(uint256)", motionId));

        assertTrue(objected, "objection");

        assertEq(easyTrack.getMotions().length, motionsBefore, "motions after rejection");

        _expectEnactRevert(motionId, callData, "MOTION_NOT_FOUND");

        assertFalse(guardianSignals.isGuardian(guardianA), "guardian after the attempt");
    }

    // --- helpers ---

    /// @dev Add a guardian through the facade as the executor, a precondition only
    function _addGuardianDirectly(address guardian) private {
        vm.prank(evmScriptExecutor);
        lidoLendOwner.addGuardian(MARKET_ID, guardian);

        assertTrue(guardianSignals.isGuardian(guardian), "setup: guardian added");
    }

    function _newSuspectWindow() private view returns (uint256) {
        return guardianSignals.getSuspectWindow() != SUSPECT_WINDOW
            ? SUSPECT_WINDOW
            : OTHER_SUSPECT_WINDOW;
    }

    function _guardianCallData(uint8 action, address guardian, uint256 newQuorum)
        private
        pure
        returns (bytes memory)
    {
        return _actionCallData(action, abi.encode(MARKET_ID, guardian, newQuorum));
    }

    function _quorumCallData(uint256 newQuorum) private pure returns (bytes memory) {
        return _actionCallData(SET_GUARDIANS_QUORUM, abi.encode(MARKET_ID, newQuorum));
    }

    function _suspectWindowCallData(uint256 newWindow) private pure returns (bytes memory) {
        return _actionCallData(SET_SUSPECT_WINDOW, abi.encode(MARKET_ID, newWindow));
    }
}
