// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.6;

import {Test} from "forge-std/Test.sol";
import {
    LidoLendGuardianActions
} from "contracts/EVMScriptFactories/lidoLendFactories/LidoLendGuardianActions.sol";
import {GuardianSignalsStub} from "contracts/test/GuardianSignalsStub.sol";
import {LidoLendCoreStub} from "contracts/test/LidoLendCoreStub.sol";
import {LidoLendMarketControllerStub} from "contracts/test/LidoLendMarketControllerStub.sol";
import {LidoLendOwnerStub} from "contracts/test/LidoLendOwnerStub.sol";
import {EVMScripts} from "test/foundry/unit/helpers/EVMScripts.sol";

contract LidoLendGuardianActionsTest is Test {
    bytes32 internal constant MARKET_ID = bytes32(uint256(1));
    bytes32 internal constant SECOND_MARKET_ID = bytes32(uint256(2));
    bytes32 internal constant UNKNOWN_MARKET_ID = bytes32(uint256(3));
    uint256 internal constant MAX_GUARDIANS_COUNT = 32;
    uint256 internal constant MAX_SUSPECT_WINDOW = 30 days;
    uint256 internal constant SUSPECT_WINDOW = 7200;

    address internal owner = makeAddr("owner");
    address internal stranger = makeAddr("stranger");
    address internal guardian = makeAddr("guardian");
    address internal oldGuardian = makeAddr("oldGuardian");
    address internal otherGuardian = makeAddr("otherGuardian");
    address internal account = makeAddr("account");
    address internal secondAccount = makeAddr("secondAccount");

    GuardianSignalsStub internal guardianSignalsStub;
    LidoLendCoreStub internal coreStub;
    LidoLendOwnerStub internal ownerFacade;
    LidoLendGuardianActions internal factory;

    function setUp() public {
        guardianSignalsStub = new GuardianSignalsStub();
        LidoLendMarketControllerStub controller = new LidoLendMarketControllerStub();
        controller.setGuardianSignals(address(guardianSignalsStub));
        LidoLendMarketControllerStub secondController = new LidoLendMarketControllerStub();
        secondController.setGuardianSignals(address(guardianSignalsStub));

        coreStub = new LidoLendCoreStub();
        coreStub.setMarketController(MARKET_ID, address(controller));
        coreStub.setMarketController(SECOND_MARKET_ID, address(secondController));

        ownerFacade = new LidoLendOwnerStub();
        ownerFacade.setCore(address(coreStub));

        factory = new LidoLendGuardianActions(owner, address(ownerFacade));

        vm.label(address(guardianSignalsStub), "guardianSignalsStub");
        vm.label(address(coreStub), "coreStub");
        vm.label(address(ownerFacade), "ownerFacade");
        vm.label(address(factory), "lidoLendGuardianActions");
    }

    function test_SetsInitialState() external view {
        assertEq(factory.trustedCaller(), owner, "trustedCaller");
        assertEq(factory.lidoLendOwner(), address(ownerFacade), "lidoLendOwner");
        assertEq(factory.lidoLend(), address(coreStub), "lidoLend");
    }

    function test_RevertWhen_TrustedCallerIsZero() external {
        vm.expectRevert("TRUSTED_CALLER_IS_ZERO_ADDRESS");
        new LidoLendGuardianActions(address(0), address(ownerFacade));
    }

    function test_RevertWhen_LidoLendOwnerHasNoCode() external {
        // the constructor reads LIDO_LEND() from the facade
        vm.expectRevert(bytes(""));
        new LidoLendGuardianActions(owner, address(0));
    }

    function test_RevertWhen_CreateEVMScriptCalledByStranger() external {
        vm.expectRevert("CALLER_IS_FORBIDDEN");
        factory.createEVMScript(stranger, _addGuardianCallData(MARKET_ID, guardian, 1));
    }

    // AddGuardian

    function test_CreatesAddGuardianEVMScript() external {
        _addGuardians(3);
        guardianSignalsStub.setQuorum(3);

        bytes memory evmScript =
            factory.createEVMScript(owner, _addGuardianCallData(MARKET_ID, guardian, 4));

        bytes[] memory datas = new bytes[](2);
        datas[0] =
            abi.encodeWithSelector(LidoLendOwnerStub.addGuardian.selector, MARKET_ID, guardian);
        datas[1] =
            abi.encodeWithSelector(LidoLendOwnerStub.setGuardiansQuorum.selector, MARKET_ID, 4);
        assertEq(evmScript, EVMScripts.encodeCallScript(address(ownerFacade), datas), "evmScript");
    }

    function test_AddsFirstGuardianWithQuorumOfOne() external view {
        bytes memory evmScript =
            factory.createEVMScript(owner, _addGuardianCallData(MARKET_ID, guardian, 1));

        bytes[] memory datas = new bytes[](2);
        datas[0] =
            abi.encodeWithSelector(LidoLendOwnerStub.addGuardian.selector, MARKET_ID, guardian);
        datas[1] =
            abi.encodeWithSelector(LidoLendOwnerStub.setGuardiansQuorum.selector, MARKET_ID, 1);
        assertEq(evmScript, EVMScripts.encodeCallScript(address(ownerFacade), datas), "evmScript");
    }

    function test_AddsGuardianUpToMaxCount() external {
        _addGuardians(MAX_GUARDIANS_COUNT - 1);

        bytes memory evmScript = factory.createEVMScript(
            owner, _addGuardianCallData(MARKET_ID, guardian, MAX_GUARDIANS_COUNT)
        );

        bytes[] memory datas = new bytes[](2);
        datas[0] =
            abi.encodeWithSelector(LidoLendOwnerStub.addGuardian.selector, MARKET_ID, guardian);
        datas[1] = abi.encodeWithSelector(
            LidoLendOwnerStub.setGuardiansQuorum.selector, MARKET_ID, MAX_GUARDIANS_COUNT
        );
        assertEq(evmScript, EVMScripts.encodeCallScript(address(ownerFacade), datas), "evmScript");
    }

    function test_RevertWhen_AddedGuardianIsZero() external {
        vm.expectRevert("ZERO_GUARDIAN");
        factory.createEVMScript(owner, _addGuardianCallData(MARKET_ID, address(0), 1));
    }

    function test_RevertWhen_AddGuardianMarketIsNotFound() external {
        vm.expectRevert("MARKET_NOT_FOUND");
        factory.createEVMScript(owner, _addGuardianCallData(UNKNOWN_MARKET_ID, guardian, 1));
    }

    function test_RevertWhen_GuardianIsAlreadyAdded() external {
        guardianSignalsStub.setGuardian(guardian, true);

        vm.expectRevert("GUARDIAN_ALREADY_ADDED");
        factory.createEVMScript(owner, _addGuardianCallData(MARKET_ID, guardian, 1));
    }

    function test_RevertWhen_AddedGuardianIsDelegate() external {
        guardianSignalsStub.setGuardian(otherGuardian, true);
        guardianSignalsStub.setDelegate(otherGuardian, guardian);

        vm.expectRevert("ACCOUNT_IS_DELEGATE");
        factory.createEVMScript(owner, _addGuardianCallData(MARKET_ID, guardian, 1));
    }

    function test_RevertWhen_MaxGuardiansReached() external {
        _addGuardians(MAX_GUARDIANS_COUNT);

        vm.expectRevert("MAX_GUARDIANS_REACHED");
        factory.createEVMScript(owner, _addGuardianCallData(MARKET_ID, guardian, 1));
    }

    function test_RevertWhen_AddGuardianQuorumIsZero() external {
        vm.expectRevert("INVALID_QUORUM");
        factory.createEVMScript(owner, _addGuardianCallData(MARKET_ID, guardian, 0));
    }

    function test_RevertWhen_AddGuardianQuorumExceedsNewGuardianCount() external {
        _addGuardians(2);

        vm.expectRevert("INVALID_QUORUM");
        factory.createEVMScript(owner, _addGuardianCallData(MARKET_ID, guardian, 4));
    }

    function test_RevertWhen_GuardianIsAddedAfterCreation() external {
        bytes memory callData = _addGuardianCallData(MARKET_ID, guardian, 1);
        factory.createEVMScript(owner, callData);

        guardianSignalsStub.setGuardian(guardian, true);

        vm.expectRevert("GUARDIAN_ALREADY_ADDED");
        factory.createEVMScript(owner, callData);
    }

    // RemoveGuardian

    function test_CreatesRemoveGuardianEVMScript() external {
        guardianSignalsStub.setGuardian(guardian, true);
        _addGuardians(2);

        uint256[3] memory currentQuorums = [uint256(2), 1, 1];
        uint256[3] memory newQuorums = [uint256(1), 1, 2];
        for (uint256 i; i < currentQuorums.length; ++i) {
            guardianSignalsStub.setQuorum(currentQuorums[i]);

            bytes memory evmScript = factory.createEVMScript(
                owner, _removeGuardianCallData(MARKET_ID, guardian, newQuorums[i])
            );

            bytes[] memory datas = new bytes[](2);
            datas[0] = abi.encodeWithSelector(
                LidoLendOwnerStub.setGuardiansQuorum.selector, MARKET_ID, newQuorums[i]
            );
            datas[1] = abi.encodeWithSelector(
                LidoLendOwnerStub.removeGuardian.selector, MARKET_ID, guardian
            );
            assertEq(
                evmScript, EVMScripts.encodeCallScript(address(ownerFacade), datas), "evmScript"
            );
        }
    }

    function test_RevertWhen_RemoveGuardianMarketIsNotFound() external {
        vm.expectRevert("MARKET_NOT_FOUND");
        factory.createEVMScript(owner, _removeGuardianCallData(UNKNOWN_MARKET_ID, guardian, 1));
    }

    function test_RevertWhen_RemovedGuardianIsNotFound() external {
        vm.expectRevert("GUARDIAN_NOT_FOUND");
        factory.createEVMScript(owner, _removeGuardianCallData(MARKET_ID, guardian, 1));
    }

    function test_RevertWhen_RemovingLastGuardian() external {
        guardianSignalsStub.setGuardian(guardian, true);
        guardianSignalsStub.setQuorum(1);

        vm.expectRevert("INVALID_QUORUM");
        factory.createEVMScript(owner, _removeGuardianCallData(MARKET_ID, guardian, 1));
    }

    function test_RevertWhen_RemoveGuardianQuorumIsZero() external {
        guardianSignalsStub.setGuardian(guardian, true);
        _addGuardians(1);

        vm.expectRevert("INVALID_QUORUM");
        factory.createEVMScript(owner, _removeGuardianCallData(MARKET_ID, guardian, 0));
    }

    function test_RevertWhen_RemoveGuardianQuorumExceedsRemainingGuardians() external {
        guardianSignalsStub.setGuardian(guardian, true);
        _addGuardians(2);
        guardianSignalsStub.setQuorum(3);

        vm.expectRevert("INVALID_QUORUM");
        factory.createEVMScript(owner, _removeGuardianCallData(MARKET_ID, guardian, 3));
    }

    // ReplaceGuardian

    function test_CreatesReplaceGuardianEVMScript() external {
        guardianSignalsStub.setGuardian(oldGuardian, true);

        uint256[2] memory currentQuorums = [uint256(0), 1];
        for (uint256 i; i < currentQuorums.length; ++i) {
            guardianSignalsStub.setQuorum(currentQuorums[i]);

            bytes memory evmScript = factory.createEVMScript(
                owner, _replaceGuardianCallData(MARKET_ID, oldGuardian, guardian)
            );

            assertEq(evmScript, _replaceGuardianScript(oldGuardian, guardian), "evmScript");
        }
    }

    function test_ReplacesGuardianWithItsOwnDelegate() external {
        // the owner clears oldGuardian's delegation before adding the replacement
        guardianSignalsStub.setGuardian(oldGuardian, true);
        guardianSignalsStub.setDelegate(oldGuardian, guardian);

        bytes memory evmScript = factory.createEVMScript(
            owner, _replaceGuardianCallData(MARKET_ID, oldGuardian, guardian)
        );

        assertEq(evmScript, _replaceGuardianScript(oldGuardian, guardian), "evmScript");
    }

    function test_RevertWhen_ReplacementGuardianIsZero() external {
        vm.expectRevert("ZERO_GUARDIAN");
        factory.createEVMScript(owner, _replaceGuardianCallData(MARKET_ID, oldGuardian, address(0)));
    }

    function test_RevertWhen_ReplaceGuardianMarketIsNotFound() external {
        vm.expectRevert("MARKET_NOT_FOUND");
        factory.createEVMScript(
            owner, _replaceGuardianCallData(UNKNOWN_MARKET_ID, oldGuardian, guardian)
        );
    }

    function test_RevertWhen_ReplacedGuardianIsNotFound() external {
        vm.expectRevert("GUARDIAN_NOT_FOUND");
        factory.createEVMScript(owner, _replaceGuardianCallData(MARKET_ID, oldGuardian, guardian));
    }

    function test_RevertWhen_ReplacementIsAlreadyGuardian() external {
        guardianSignalsStub.setGuardian(oldGuardian, true);
        guardianSignalsStub.setGuardian(guardian, true);

        vm.expectRevert("GUARDIAN_ALREADY_ADDED");
        factory.createEVMScript(owner, _replaceGuardianCallData(MARKET_ID, oldGuardian, guardian));
    }

    function test_RevertWhen_ReplacementIsSameGuardian() external {
        guardianSignalsStub.setGuardian(oldGuardian, true);

        vm.expectRevert("GUARDIAN_ALREADY_ADDED");
        factory.createEVMScript(
            owner, _replaceGuardianCallData(MARKET_ID, oldGuardian, oldGuardian)
        );
    }

    function test_RevertWhen_ReplacementIsAnotherGuardianDelegate() external {
        guardianSignalsStub.setGuardian(oldGuardian, true);
        guardianSignalsStub.setGuardian(otherGuardian, true);
        guardianSignalsStub.setDelegate(otherGuardian, guardian);

        vm.expectRevert("ACCOUNT_IS_DELEGATE");
        factory.createEVMScript(owner, _replaceGuardianCallData(MARKET_ID, oldGuardian, guardian));
    }

    // SetGuardiansQuorum

    function test_CreatesSetGuardiansQuorumEVMScript() external {
        _addGuardians(2);

        bytes memory evmScript = factory.createEVMScript(owner, _setQuorumCallData(MARKET_ID, 2));

        assertEq(
            evmScript,
            EVMScripts.encodeCallScript(
                address(ownerFacade),
                abi.encodeWithSelector(LidoLendOwnerStub.setGuardiansQuorum.selector, MARKET_ID, 2)
            ),
            "evmScript"
        );
    }

    function test_RevertWhen_SetQuorumMarketIsNotFound() external {
        vm.expectRevert("MARKET_NOT_FOUND");
        factory.createEVMScript(owner, _setQuorumCallData(UNKNOWN_MARKET_ID, 2));
    }

    function test_RevertWhen_QuorumIsSame() external {
        _addGuardians(2);
        guardianSignalsStub.setQuorum(2);

        vm.expectRevert("SAME_QUORUM");
        factory.createEVMScript(owner, _setQuorumCallData(MARKET_ID, 2));
    }

    function test_RevertWhen_QuorumExceedsGuardianCount() external {
        _addGuardians(1);

        vm.expectRevert("INVALID_QUORUM");
        factory.createEVMScript(owner, _setQuorumCallData(MARKET_ID, 2));
    }

    function test_RevertWhen_QuorumIsZero() external {
        // a non-zero current quorum, otherwise SAME_QUORUM masks the zero-quorum branch
        _addGuardians(1);
        guardianSignalsStub.setQuorum(1);

        vm.expectRevert("INVALID_QUORUM");
        factory.createEVMScript(owner, _setQuorumCallData(MARKET_ID, 0));
    }

    function test_RevertWhen_GuardianIsRemovedAfterCreation() external {
        _addGuardians(2);
        bytes memory callData = _setQuorumCallData(MARKET_ID, 2);
        factory.createEVMScript(owner, callData);

        guardianSignalsStub.setGuardian(address(uint160(1)), false);

        vm.expectRevert("INVALID_QUORUM");
        factory.createEVMScript(owner, callData);
    }

    // SetSuspectWindow

    function test_CreatesSetSuspectWindowEVMScript() external view {
        uint256[2] memory windows = [SUSPECT_WINDOW, MAX_SUSPECT_WINDOW];
        for (uint256 i; i < windows.length; ++i) {
            bytes memory evmScript =
                factory.createEVMScript(owner, _setSuspectWindowCallData(MARKET_ID, windows[i]));

            assertEq(evmScript, _setSuspectWindowScript(windows[i]), "evmScript");
        }
    }

    function test_CreatesZeroSuspectWindowEVMScript() external {
        guardianSignalsStub.setSuspectWindow(SUSPECT_WINDOW);

        bytes memory evmScript =
            factory.createEVMScript(owner, _setSuspectWindowCallData(MARKET_ID, 0));

        assertEq(evmScript, _setSuspectWindowScript(0), "evmScript");
    }

    function test_RevertWhen_SetSuspectWindowMarketIsNotFound() external {
        vm.expectRevert("MARKET_NOT_FOUND");
        factory.createEVMScript(owner, _setSuspectWindowCallData(UNKNOWN_MARKET_ID, SUSPECT_WINDOW));
    }

    function test_RevertWhen_SuspectWindowIsSame() external {
        guardianSignalsStub.setSuspectWindow(SUSPECT_WINDOW);

        vm.expectRevert("SAME_SUSPECT_WINDOW");
        factory.createEVMScript(owner, _setSuspectWindowCallData(MARKET_ID, SUSPECT_WINDOW));
    }

    function test_RevertWhen_SuspectWindowIsTooHigh() external {
        vm.expectRevert("SUSPECT_WINDOW_TOO_HIGH");
        factory.createEVMScript(owner, _setSuspectWindowCallData(MARKET_ID, MAX_SUSPECT_WINDOW + 1));
    }

    // UnbanAccounts

    function test_CreatesUnbanAccountsEVMScript() external view {
        LidoLendGuardianActions.UnbanRequest[] memory requests =
            new LidoLendGuardianActions.UnbanRequest[](1);
        requests[0] = _unbanRequest(account, MARKET_ID, SECOND_MARKET_ID);

        bytes memory evmScript = factory.createEVMScript(owner, _unbanCallData(requests));

        assertEq(
            evmScript,
            EVMScripts.encodeCallScript(
                address(ownerFacade), _unbanData(requests[0].marketIds, account)
            ),
            "evmScript"
        );
    }

    function test_CreatesUnbanAccountsEVMScriptWithMixedBanState() external {
        // the downstream unban is idempotent, so an already unbanned market is accepted
        guardianSignalsStub.setBanned(MARKET_ID, account, true);
        LidoLendGuardianActions.UnbanRequest[] memory requests =
            new LidoLendGuardianActions.UnbanRequest[](1);
        requests[0] = _unbanRequest(account, MARKET_ID, SECOND_MARKET_ID);

        bytes memory evmScript = factory.createEVMScript(owner, _unbanCallData(requests));

        assertEq(
            evmScript,
            EVMScripts.encodeCallScript(
                address(ownerFacade), _unbanData(requests[0].marketIds, account)
            ),
            "evmScript"
        );
    }

    function test_CreatesUnbanAccountsEVMScriptPerAccount() external view {
        LidoLendGuardianActions.UnbanRequest[] memory requests =
            new LidoLendGuardianActions.UnbanRequest[](2);
        requests[0] = _unbanRequest(account, MARKET_ID);
        requests[1] = _unbanRequest(secondAccount, SECOND_MARKET_ID);

        bytes memory evmScript = factory.createEVMScript(owner, _unbanCallData(requests));

        bytes[] memory datas = new bytes[](2);
        datas[0] = _unbanData(requests[0].marketIds, account);
        datas[1] = _unbanData(requests[1].marketIds, secondAccount);
        assertEq(evmScript, EVMScripts.encodeCallScript(address(ownerFacade), datas), "evmScript");
    }

    function test_RevertWhen_UnbanRequestsListIsEmpty() external {
        vm.expectRevert("EMPTY_REQUESTS_LIST");
        factory.createEVMScript(
            owner, _unbanCallData(new LidoLendGuardianActions.UnbanRequest[](0))
        );
    }

    function test_RevertWhen_UnbanMarketsListIsEmpty() external {
        LidoLendGuardianActions.UnbanRequest[] memory requests =
            new LidoLendGuardianActions.UnbanRequest[](2);
        requests[0] = _unbanRequest(account, MARKET_ID);
        requests[1] = LidoLendGuardianActions.UnbanRequest(secondAccount, new bytes32[](0));

        vm.expectRevert("EMPTY_MARKETS_LIST");
        factory.createEVMScript(owner, _unbanCallData(requests));
    }

    function test_RevertWhen_UnbanMarketIsNotFound() external {
        LidoLendGuardianActions.UnbanRequest[] memory requests =
            new LidoLendGuardianActions.UnbanRequest[](1);
        requests[0] = _unbanRequest(account, MARKET_ID, UNKNOWN_MARKET_ID);

        vm.expectRevert("MARKET_NOT_FOUND");
        factory.createEVMScript(owner, _unbanCallData(requests));
    }

    // Envelope

    function test_RevertWhen_ActionIsOutOfRange() external {
        // the enum decoder rejects the ordinal before the INVALID_ACTION fallback is reached
        vm.expectRevert(bytes(""));
        factory.createEVMScript(owner, abi.encode(uint8(6), abi.encode(MARKET_ID, uint256(1))));

        vm.expectRevert(bytes(""));
        factory.createEVMScript(owner, abi.encode(uint8(255), bytes("")));
    }

    function test_RevertWhen_CallDataIsMalformed() external {
        vm.expectRevert(bytes(""));
        factory.createEVMScript(owner, hex"000000");
    }

    function test_RevertWhen_PayloadIsMalformed() external {
        for (uint8 action; action <= 5; ++action) {
            vm.expectRevert(bytes(""));
            factory.createEVMScript(owner, abi.encode(action, hex"000000"));
        }
    }

    function test_DecodesAddGuardianCallData() external view {
        (LidoLendGuardianActions.Action action, bytes memory payload) =
            factory.decodeEVMScriptCallData(_addGuardianCallData(MARKET_ID, guardian, 4));
        (bytes32 marketId, address decodedGuardian, uint256 newQuorum) =
            factory.decodeAddGuardianPayload(payload);

        assertEq(uint8(action), uint8(LidoLendGuardianActions.Action.AddGuardian), "action");
        assertEq(marketId, MARKET_ID, "marketId");
        assertEq(decodedGuardian, guardian, "guardian");
        assertEq(newQuorum, 4, "newQuorum");
    }

    function test_DecodesRemoveGuardianCallData() external view {
        (LidoLendGuardianActions.Action action, bytes memory payload) =
            factory.decodeEVMScriptCallData(_removeGuardianCallData(MARKET_ID, guardian, 1));
        (bytes32 marketId, address decodedGuardian, uint256 newQuorum) =
            factory.decodeRemoveGuardianPayload(payload);

        assertEq(uint8(action), uint8(LidoLendGuardianActions.Action.RemoveGuardian), "action");
        assertEq(marketId, MARKET_ID, "marketId");
        assertEq(decodedGuardian, guardian, "guardian");
        assertEq(newQuorum, 1, "newQuorum");
    }

    function test_DecodesReplaceGuardianCallData() external view {
        (LidoLendGuardianActions.Action action, bytes memory payload) = factory.decodeEVMScriptCallData(
            _replaceGuardianCallData(MARKET_ID, oldGuardian, guardian)
        );
        (bytes32 marketId, address decodedOld, address decodedNew) =
            factory.decodeReplaceGuardianPayload(payload);

        assertEq(uint8(action), uint8(LidoLendGuardianActions.Action.ReplaceGuardian), "action");
        assertEq(marketId, MARKET_ID, "marketId");
        assertEq(decodedOld, oldGuardian, "oldGuardian");
        assertEq(decodedNew, guardian, "newGuardian");
    }

    function test_DecodesSetGuardiansQuorumCallData() external view {
        (LidoLendGuardianActions.Action action, bytes memory payload) =
            factory.decodeEVMScriptCallData(_setQuorumCallData(MARKET_ID, 2));
        (bytes32 marketId, uint256 newQuorum) = factory.decodeSetGuardiansQuorumPayload(payload);

        assertEq(uint8(action), uint8(LidoLendGuardianActions.Action.SetGuardiansQuorum), "action");
        assertEq(marketId, MARKET_ID, "marketId");
        assertEq(newQuorum, 2, "newQuorum");
    }

    function test_DecodesSetSuspectWindowCallData() external view {
        (LidoLendGuardianActions.Action action, bytes memory payload) =
            factory.decodeEVMScriptCallData(_setSuspectWindowCallData(MARKET_ID, SUSPECT_WINDOW));
        (bytes32 marketId, uint256 newSuspectWindow) =
            factory.decodeSetSuspectWindowPayload(payload);

        assertEq(uint8(action), uint8(LidoLendGuardianActions.Action.SetSuspectWindow), "action");
        assertEq(marketId, MARKET_ID, "marketId");
        assertEq(newSuspectWindow, SUSPECT_WINDOW, "newSuspectWindow");
    }

    function test_DecodesUnbanAccountsCallData() external view {
        LidoLendGuardianActions.UnbanRequest[] memory requests =
            new LidoLendGuardianActions.UnbanRequest[](2);
        requests[0] = _unbanRequest(account, MARKET_ID);
        requests[1] = _unbanRequest(secondAccount, SECOND_MARKET_ID);

        (LidoLendGuardianActions.Action action, bytes memory payload) =
            factory.decodeEVMScriptCallData(_unbanCallData(requests));
        LidoLendGuardianActions.UnbanRequest[] memory decoded =
            factory.decodeUnbanAccountsPayload(payload);

        assertEq(uint8(action), uint8(LidoLendGuardianActions.Action.UnbanAccounts), "action");
        assertEq(abi.encode(decoded), abi.encode(requests), "requests");
    }

    function test_RevertWhen_DecodingMalformedCallData() external {
        vm.expectRevert(bytes(""));
        factory.decodeEVMScriptCallData(hex"000000");

        vm.expectRevert(bytes(""));
        factory.decodeEVMScriptCallData(abi.encode(uint8(6), bytes("")));

        vm.expectRevert(bytes(""));
        factory.decodeAddGuardianPayload(hex"000000");

        vm.expectRevert(bytes(""));
        factory.decodeRemoveGuardianPayload(hex"000000");

        vm.expectRevert(bytes(""));
        factory.decodeReplaceGuardianPayload(hex"000000");

        vm.expectRevert(bytes(""));
        factory.decodeSetGuardiansQuorumPayload(hex"000000");

        vm.expectRevert(bytes(""));
        factory.decodeSetSuspectWindowPayload(hex"000000");

        vm.expectRevert(bytes(""));
        factory.decodeUnbanAccountsPayload(hex"000000");
    }

    /// @dev Adds `count` guardians `address(1)`, `address(2)`, ... through the stub's test setter
    function _addGuardians(uint256 count) private {
        for (uint256 i = 1; i <= count; ++i) {
            guardianSignalsStub.setGuardian(address(uint160(i)), true);
        }
    }

    function _addGuardianCallData(bytes32 marketId, address newGuardian, uint256 newQuorum)
        private
        pure
        returns (bytes memory)
    {
        return abi.encode(
            LidoLendGuardianActions.Action.AddGuardian, abi.encode(marketId, newGuardian, newQuorum)
        );
    }

    function _removeGuardianCallData(bytes32 marketId, address removed, uint256 newQuorum)
        private
        pure
        returns (bytes memory)
    {
        return abi.encode(
            LidoLendGuardianActions.Action.RemoveGuardian, abi.encode(marketId, removed, newQuorum)
        );
    }

    function _replaceGuardianCallData(bytes32 marketId, address replaced, address replacement)
        private
        pure
        returns (bytes memory)
    {
        return abi.encode(
            LidoLendGuardianActions.Action.ReplaceGuardian,
            abi.encode(marketId, replaced, replacement)
        );
    }

    function _setQuorumCallData(bytes32 marketId, uint256 newQuorum)
        private
        pure
        returns (bytes memory)
    {
        return abi.encode(
            LidoLendGuardianActions.Action.SetGuardiansQuorum, abi.encode(marketId, newQuorum)
        );
    }

    function _setSuspectWindowCallData(bytes32 marketId, uint256 newSuspectWindow)
        private
        pure
        returns (bytes memory)
    {
        return abi.encode(
            LidoLendGuardianActions.Action.SetSuspectWindow, abi.encode(marketId, newSuspectWindow)
        );
    }

    function _unbanCallData(LidoLendGuardianActions.UnbanRequest[] memory requests)
        private
        pure
        returns (bytes memory)
    {
        return abi.encode(LidoLendGuardianActions.Action.UnbanAccounts, abi.encode(requests));
    }

    function _unbanRequest(address unbanned, bytes32 marketId)
        private
        pure
        returns (LidoLendGuardianActions.UnbanRequest memory)
    {
        bytes32[] memory marketIds = new bytes32[](1);
        marketIds[0] = marketId;
        return LidoLendGuardianActions.UnbanRequest(unbanned, marketIds);
    }

    function _unbanRequest(address unbanned, bytes32 marketId, bytes32 secondMarketId)
        private
        pure
        returns (LidoLendGuardianActions.UnbanRequest memory)
    {
        bytes32[] memory marketIds = new bytes32[](2);
        marketIds[0] = marketId;
        marketIds[1] = secondMarketId;
        return LidoLendGuardianActions.UnbanRequest(unbanned, marketIds);
    }

    function _unbanData(bytes32[] memory marketIds, address unbanned)
        private
        pure
        returns (bytes memory)
    {
        return abi.encodeWithSelector(
            LidoLendOwnerStub.unbanGuardianSignals.selector, marketIds, unbanned
        );
    }

    function _replaceGuardianScript(address replaced, address replacement)
        private
        view
        returns (bytes memory)
    {
        return EVMScripts.encodeCallScript(
            address(ownerFacade),
            abi.encodeWithSelector(
                LidoLendOwnerStub.replaceGuardian.selector, MARKET_ID, replaced, replacement
            )
        );
    }

    function _setSuspectWindowScript(uint256 newSuspectWindow) private view returns (bytes memory) {
        return EVMScripts.encodeCallScript(
            address(ownerFacade),
            abi.encodeWithSelector(
                LidoLendOwnerStub.setGuardiansSuspectWindow.selector, MARKET_ID, newSuspectWindow
            )
        );
    }
}
