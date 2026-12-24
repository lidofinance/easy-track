// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.6;

import {Test, Vm} from "forge-std/Test.sol";
import {
    ExecuteTreasuryRoleTransactions
} from "contracts/EVMScriptFactories/ExecuteTreasuryRoleTransactions.sol";
import {EasyTrackStub} from "test/foundry/unit/stubs/EasyTrackStub.sol";
import {RolesStub} from "test/foundry/unit/stubs/RolesStub.sol";
import {EVMScripts} from "test/foundry/unit/helpers/EVMScripts.sol";

contract ExecuteTreasuryRoleTransactionsTest is Test {
    event CounterRaised(uint256 _counter, address indexed _caller);
    event PolicyVersionRaised(uint256 _policyVersion);
    event ExecTransactionWithRole(
        address to, uint256 value, bytes data, uint8 operation, bytes32 roleKey, bool shouldRevert
    );

    uint256 internal constant MAX_WRITES = 64;

    bytes32 internal constant GOVERNANCE_ROLE = keccak256("governance");
    bytes32 internal constant PAYOUT_ROLE = keccak256("payout");

    /// @dev Roles v2 reports `Status.FunctionNotAllowed` with the refused selector as the info
    uint8 internal constant FUNCTION_NOT_ALLOWED = 3;

    address internal trustedCaller = makeAddr("trustedCaller");
    address internal executor = makeAddr("executor");
    address internal newExecutor = makeAddr("newExecutor");
    address internal emergencySafe = makeAddr("emergencySafe");
    address internal voting = makeAddr("voting");
    address internal stranger = makeAddr("stranger");
    address internal target = makeAddr("target");

    EasyTrackStub internal easyTrack;
    RolesStub internal operatorModifier;
    RolesStub internal safetyModifier;
    RolesStub internal ordersModifier;
    RolesStub internal firstLossModifier;

    ExecuteTreasuryRoleTransactions internal executeTreasuryRoleTransactions;

    function setUp() public {
        easyTrack = new EasyTrackStub();
        easyTrack.setEVMScriptExecutor(executor);

        operatorModifier = new RolesStub();
        safetyModifier = new RolesStub();
        ordersModifier = new RolesStub();
        firstLossModifier = new RolesStub();

        executeTreasuryRoleTransactions = new ExecuteTreasuryRoleTransactions(_config());

        vm.label(address(easyTrack), "easyTrack");
        vm.label(address(operatorModifier), "operatorModifier");
        vm.label(address(safetyModifier), "safetyModifier");
        vm.label(address(ordersModifier), "ordersModifier");
        vm.label(address(firstLossModifier), "firstLossModifier");
        vm.label(address(executeTreasuryRoleTransactions), "executeTreasuryRoleTransactions");
    }

    // --- constructor ---

    function test_SetsInitialState() external view {
        assertEq(executeTreasuryRoleTransactions.trustedCaller(), trustedCaller, "trustedCaller");
        assertEq(
            address(executeTreasuryRoleTransactions.easyTrack()), address(easyTrack), "easyTrack"
        );
        assertEq(executeTreasuryRoleTransactions.emergencySafe(), emergencySafe, "emergencySafe");
        assertEq(executeTreasuryRoleTransactions.voting(), voting, "voting");
        assertEq(
            executeTreasuryRoleTransactions.operatorModifier(),
            address(operatorModifier),
            "operatorModifier"
        );
        assertEq(
            executeTreasuryRoleTransactions.safetyModifier(),
            address(safetyModifier),
            "safetyModifier"
        );
        assertEq(
            executeTreasuryRoleTransactions.ordersModifier(),
            address(ordersModifier),
            "ordersModifier"
        );
        assertEq(
            executeTreasuryRoleTransactions.firstLossModifier(),
            address(firstLossModifier),
            "firstLossModifier"
        );
        assertEq(executeTreasuryRoleTransactions.MAX_WRITES(), MAX_WRITES, "MAX_WRITES");
        assertEq(executeTreasuryRoleTransactions.counter(), 0, "counter");
        assertEq(executeTreasuryRoleTransactions.policyVersion(), 0, "policyVersion");
    }

    function test_RevertWhen_TrustedCallerIsZero() external {
        ExecuteTreasuryRoleTransactions.Config memory config = _config();
        config.trustedCaller = address(0);

        vm.expectRevert("TRUSTED_CALLER_IS_ZERO_ADDRESS");
        new ExecuteTreasuryRoleTransactions(config);
    }

    function test_RevertWhen_EasyTrackIsZero() external {
        ExecuteTreasuryRoleTransactions.Config memory config = _config();
        config.easyTrack = address(0);

        vm.expectRevert("ZERO_EASY_TRACK");
        new ExecuteTreasuryRoleTransactions(config);
    }

    function test_RevertWhen_EmergencySafeIsZero() external {
        ExecuteTreasuryRoleTransactions.Config memory config = _config();
        config.emergencySafe = address(0);

        vm.expectRevert("ZERO_EMERGENCY_SAFE");
        new ExecuteTreasuryRoleTransactions(config);
    }

    function test_RevertWhen_VotingIsZero() external {
        ExecuteTreasuryRoleTransactions.Config memory config = _config();
        config.voting = address(0);

        vm.expectRevert("ZERO_VOTING");
        new ExecuteTreasuryRoleTransactions(config);
    }

    function test_RevertWhen_OperatorModifierIsZero() external {
        ExecuteTreasuryRoleTransactions.Config memory config = _config();
        config.operatorModifier = address(0);

        vm.expectRevert("ZERO_OPERATOR_MODIFIER");
        new ExecuteTreasuryRoleTransactions(config);
    }

    function test_RevertWhen_SafetyModifierIsZero() external {
        ExecuteTreasuryRoleTransactions.Config memory config = _config();
        config.safetyModifier = address(0);

        vm.expectRevert("ZERO_SAFETY_MODIFIER");
        new ExecuteTreasuryRoleTransactions(config);
    }

    function test_RevertWhen_OrdersModifierIsZero() external {
        ExecuteTreasuryRoleTransactions.Config memory config = _config();
        config.ordersModifier = address(0);

        vm.expectRevert("ZERO_ORDERS_MODIFIER");
        new ExecuteTreasuryRoleTransactions(config);
    }

    function test_RevertWhen_FirstLossModifierIsZero() external {
        ExecuteTreasuryRoleTransactions.Config memory config = _config();
        config.firstLossModifier = address(0);

        vm.expectRevert("ZERO_FIRST_LOSS_MODIFIER");
        new ExecuteTreasuryRoleTransactions(config);
    }

    /// @dev Covers each of the six pairs of modifiers, with the second set to the first
    function test_RevertWhen_ModifiersAreNotDistinct() external {
        for (uint256 i; i < 4; ++i) {
            for (uint256 j = i + 1; j < 4; ++j) {
                address[4] memory modifiers = _modifiers();
                modifiers[j] = modifiers[i];

                vm.expectRevert("DUPLICATE_MODIFIER");
                new ExecuteTreasuryRoleTransactions(_config(modifiers));
            }
        }
    }

    // --- createEVMScript ---

    function test_CreatesEVMScript() external view {
        bytes memory callData = _callData(0, 0, _single(_policyWrite()));

        bytes memory evmScript =
            executeTreasuryRoleTransactions.createEVMScript(trustedCaller, callData);

        assertEq(evmScript, _applyMotionScript(callData), "evmScript");
    }

    function test_CreatesEVMScriptAtRaisedCounter() external {
        vm.prank(emergencySafe);
        executeTreasuryRoleTransactions.raiseCounter();

        bytes memory callData = _callData(1, 0, _single(_actionWrite()));

        assertEq(
            executeTreasuryRoleTransactions.createEVMScript(trustedCaller, callData),
            _applyMotionScript(callData),
            "evmScript"
        );
    }

    function test_AcceptsMaxWrites() external view {
        ExecuteTreasuryRoleTransactions.Write[] memory writes =
            new ExecuteTreasuryRoleTransactions.Write[](MAX_WRITES);
        for (uint256 i; i < writes.length; ++i) {
            writes[i] = _actionWrite();
        }

        bytes memory callData = _callData(0, 0, writes);

        assertEq(
            executeTreasuryRoleTransactions.createEVMScript(trustedCaller, callData),
            _applyMotionScript(callData),
            "evmScript"
        );
    }

    function test_RevertWhen_CreatorIsNotTrusted() external {
        vm.expectRevert("CALLER_IS_FORBIDDEN");
        executeTreasuryRoleTransactions.createEVMScript(
            stranger, _callData(0, 0, _single(_actionWrite()))
        );
    }

    function test_RevertWhen_NoWrites() external {
        vm.expectRevert("NO_WRITES");
        executeTreasuryRoleTransactions.createEVMScript(
            trustedCaller, _callData(0, 0, new ExecuteTreasuryRoleTransactions.Write[](0))
        );
    }

    function test_RevertWhen_TooManyWrites() external {
        ExecuteTreasuryRoleTransactions.Write[] memory writes =
            new ExecuteTreasuryRoleTransactions.Write[](MAX_WRITES + 1);
        for (uint256 i; i < writes.length; ++i) {
            writes[i] = _actionWrite();
        }

        vm.expectRevert("TOO_MANY_WRITES");
        executeTreasuryRoleTransactions.createEVMScript(trustedCaller, _callData(0, 0, writes));
    }

    function test_RevertWhen_ModifierIsUnknown() external {
        ExecuteTreasuryRoleTransactions.Write[] memory writes =
            new ExecuteTreasuryRoleTransactions.Write[](2);
        writes[0] = _actionWrite();
        writes[1] =
            ExecuteTreasuryRoleTransactions.Write(stranger, PAYOUT_ROLE, target, hex"12345678");

        vm.expectRevert("UNKNOWN_MODIFIER");
        executeTreasuryRoleTransactions.createEVMScript(trustedCaller, _callData(0, 0, writes));
    }

    function test_RevertWhen_CounterIsStaleAtCreation() external {
        vm.prank(emergencySafe);
        executeTreasuryRoleTransactions.raiseCounter();

        vm.expectRevert("STALE_COUNTER");
        executeTreasuryRoleTransactions.createEVMScript(
            trustedCaller, _callData(0, 0, _single(_actionWrite()))
        );
    }

    function test_RevertWhen_CounterIsAheadAtCreation() external {
        vm.prank(emergencySafe);
        executeTreasuryRoleTransactions.raiseCounter();

        vm.expectRevert("STALE_COUNTER");
        executeTreasuryRoleTransactions.createEVMScript(
            trustedCaller, _callData(2, 0, _single(_actionWrite()))
        );
    }

    /// @dev A policy motion is applied first, so a motion created at version 0 is behind
    function test_RevertWhen_PolicyVersionIsStaleAtCreation() external {
        vm.prank(executor);
        executeTreasuryRoleTransactions.applyMotion(_callData(0, 0, _single(_policyWrite())));

        vm.expectRevert("STALE_POLICY_VERSION");
        executeTreasuryRoleTransactions.createEVMScript(
            trustedCaller, _callData(0, 0, _single(_policyWrite()))
        );
    }

    /// @dev A write whose target is any of the four modifiers binds the policy version, also
    /// when it goes through another modifier
    function test_RevertWhen_PolicyVersionIsAheadAtCreation() external {
        address[4] memory modifiers = _modifiers();
        for (uint256 i; i < 4; ++i) {
            ExecuteTreasuryRoleTransactions.Write memory write =
                ExecuteTreasuryRoleTransactions.Write(
                    address(operatorModifier), GOVERNANCE_ROLE, modifiers[i], hex"12345678"
                );

            vm.expectRevert("STALE_POLICY_VERSION");
            executeTreasuryRoleTransactions.createEVMScript(
                trustedCaller, _callData(0, 1, _single(write))
            );
        }
    }

    /// @dev The policy write comes after an action, so the policy version is not taken from the
    /// first write alone
    function test_RevertWhen_PolicyVersionIsStaleAndPolicyWriteIsNotFirst() external {
        vm.expectRevert("STALE_POLICY_VERSION");
        executeTreasuryRoleTransactions.createEVMScript(
            trustedCaller, _callData(0, 1, _actionThenPolicy())
        );
    }

    function test_AcceptsAnyPolicyVersionForActions() external view {
        bytes memory callData = _callData(0, 7, _single(_actionWrite()));

        assertEq(
            executeTreasuryRoleTransactions.createEVMScript(trustedCaller, callData),
            _applyMotionScript(callData),
            "evmScript"
        );
    }

    function test_RevertWhen_CallDataIsMalformed() external {
        vm.expectRevert(bytes(""));
        executeTreasuryRoleTransactions.createEVMScript(trustedCaller, hex"00");
    }

    // --- applyMotion ---

    function test_AppliesWritesInOrder() external {
        ExecuteTreasuryRoleTransactions.Write[] memory writes =
            new ExecuteTreasuryRoleTransactions.Write[](2);
        writes[0] = _policyWrite();
        writes[1] = _actionWrite();
        bytes memory callData = _callData(0, 0, writes);

        vm.expectEmit(address(executeTreasuryRoleTransactions));
        emit PolicyVersionRaised(1);

        vm.expectEmit(address(operatorModifier));
        emit ExecTransactionWithRole(
            address(operatorModifier), 0, writes[0].data, 0, GOVERNANCE_ROLE, true
        );

        vm.expectEmit(address(ordersModifier));
        emit ExecTransactionWithRole(target, 0, writes[1].data, 0, PAYOUT_ROLE, true);

        vm.prank(executor);
        executeTreasuryRoleTransactions.applyMotion(callData);

        assertEq(operatorModifier.callsCount(), 1, "operatorModifier calls");
        assertEq(ordersModifier.callsCount(), 1, "ordersModifier calls");
    }

    function test_AppliesMaxWrites() external {
        ExecuteTreasuryRoleTransactions.Write[] memory writes =
            new ExecuteTreasuryRoleTransactions.Write[](MAX_WRITES);
        for (uint256 i; i < writes.length; ++i) {
            writes[i] = _actionWrite();
        }

        vm.prank(executor);
        executeTreasuryRoleTransactions.applyMotion(_callData(0, 0, writes));

        assertEq(ordersModifier.callsCount(), MAX_WRITES, "ordersModifier calls");
    }

    function test_AppliesMotionAtRaisedCounter() external {
        vm.prank(emergencySafe);
        executeTreasuryRoleTransactions.raiseCounter();

        vm.prank(executor);
        executeTreasuryRoleTransactions.applyMotion(_callData(1, 0, _single(_actionWrite())));

        assertEq(ordersModifier.callsCount(), 1, "ordersModifier calls");
    }

    function test_LeavesPolicyVersionOnAction() external {
        vm.recordLogs();

        vm.prank(executor);
        executeTreasuryRoleTransactions.applyMotion(_callData(0, 0, _single(_actionWrite())));

        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 1, "only the modifier logs");
        assertEq(logs[0].emitter, address(ordersModifier), "emitter");
        assertEq(executeTreasuryRoleTransactions.policyVersion(), 0, "policyVersion");
    }

    function test_RaisesPolicyVersionWhenPolicyWriteFollowsAction() external {
        vm.prank(executor);
        executeTreasuryRoleTransactions.applyMotion(_callData(0, 0, _actionThenPolicy()));

        assertEq(executeTreasuryRoleTransactions.policyVersion(), 1, "policyVersion");
    }

    function test_RaisesPolicyVersionOnEachPolicyMotion() external {
        vm.startPrank(executor);
        executeTreasuryRoleTransactions.applyMotion(_callData(0, 0, _single(_policyWrite())));
        executeTreasuryRoleTransactions.applyMotion(_callData(0, 1, _single(_policyWrite())));
        vm.stopPrank();

        assertEq(executeTreasuryRoleTransactions.policyVersion(), 2, "policyVersion");
    }

    /// @dev The operator modifier stands as the executor, so the `applyMotion` it calls from
    /// inside the write passes the caller check and reaches the policy version check
    function test_RaisesPolicyVersionBeforeWrites() external {
        bytes memory callData = _callData(0, 0, _single(_policyWrite()));

        easyTrack.setEVMScriptExecutor(address(operatorModifier));
        operatorModifier.setNestedMotion(callData);

        vm.prank(address(operatorModifier));
        executeTreasuryRoleTransactions.applyMotion(callData);

        assertEq(operatorModifier.policyVersionDuringWrite(), 1, "policyVersion during the write");
        assertEq(
            operatorModifier.nestedMotionRevertReason(),
            "STALE_POLICY_VERSION",
            "nested motion revert reason"
        );
    }

    function test_RevertWhen_ModifierIsUnknownAtApply() external {
        ExecuteTreasuryRoleTransactions.Write memory write =
            ExecuteTreasuryRoleTransactions.Write(stranger, PAYOUT_ROLE, target, hex"12345678");

        vm.prank(executor);
        vm.expectRevert("UNKNOWN_MODIFIER");
        executeTreasuryRoleTransactions.applyMotion(_callData(0, 0, _single(write)));
    }

    function test_RevertWhen_ApplyMotionCallerIsNotExecutor() external {
        bytes memory callData = _callData(0, 0, _single(_actionWrite()));
        address[4] memory callers = [trustedCaller, emergencySafe, voting, stranger];

        for (uint256 i; i < callers.length; ++i) {
            vm.prank(callers[i]);
            vm.expectRevert("ONLY_EVM_SCRIPT_EXECUTOR");
            executeTreasuryRoleTransactions.applyMotion(callData);
        }
    }

    function test_RevertWhen_ApplyMotionCallerIsReplacedExecutor() external {
        easyTrack.setEVMScriptExecutor(newExecutor);

        vm.prank(executor);
        vm.expectRevert("ONLY_EVM_SCRIPT_EXECUTOR");
        executeTreasuryRoleTransactions.applyMotion(_callData(0, 0, _single(_actionWrite())));
    }

    function test_AppliesMotionFromNewExecutor() external {
        easyTrack.setEVMScriptExecutor(newExecutor);

        vm.prank(newExecutor);
        executeTreasuryRoleTransactions.applyMotion(_callData(0, 0, _single(_actionWrite())));

        assertEq(ordersModifier.callsCount(), 1, "ordersModifier calls");
    }

    function test_RevertWhen_CounterIsStaleAtApply() external {
        vm.prank(voting);
        executeTreasuryRoleTransactions.raiseCounter();

        vm.prank(executor);
        vm.expectRevert("STALE_COUNTER");
        executeTreasuryRoleTransactions.applyMotion(_callData(0, 0, _single(_actionWrite())));
    }

    function test_RevertWhen_CounterIsAheadAtApply() external {
        vm.prank(executor);
        vm.expectRevert("STALE_COUNTER");
        executeTreasuryRoleTransactions.applyMotion(_callData(1, 0, _single(_actionWrite())));
    }

    /// @dev Two policy motions are created at the same version. The second fails once the first
    /// is applied.
    function test_RevertWhen_PolicyVersionIsStaleAtApply() external {
        bytes memory first = _callData(0, 0, _single(_policyWrite()));
        bytes memory second = _callData(0, 0, _single(_policyWrite()));

        vm.startPrank(executor);
        executeTreasuryRoleTransactions.applyMotion(first);

        vm.expectRevert("STALE_POLICY_VERSION");
        executeTreasuryRoleTransactions.applyMotion(second);
        vm.stopPrank();

        assertEq(executeTreasuryRoleTransactions.policyVersion(), 1, "policyVersion");
    }

    /// @dev An action created before a policy motion is applied carries the old version and
    /// still applies
    function test_AppliesActionCreatedAtOldPolicyVersion() external {
        bytes memory policy = _callData(0, 0, _single(_policyWrite()));
        bytes memory action = _callData(0, 0, _single(_actionWrite()));

        vm.startPrank(executor);
        executeTreasuryRoleTransactions.applyMotion(policy);
        executeTreasuryRoleTransactions.applyMotion(action);
        vm.stopPrank();

        assertEq(ordersModifier.callsCount(), 1, "ordersModifier calls");
    }

    function test_RevertWhen_PolicyVersionIsStaleAndPolicyWriteIsNotFirstAtApply() external {
        vm.prank(executor);
        vm.expectRevert("STALE_POLICY_VERSION");
        executeTreasuryRoleTransactions.applyMotion(_callData(0, 1, _actionThenPolicy()));
    }

    function test_RevertWhen_ModifierReverts() external {
        bytes memory reason = abi.encodeWithSignature(
            "ConditionViolation(uint8,bytes32)",
            FUNCTION_NOT_ALLOWED,
            bytes32(bytes4(hex"12345678"))
        );
        safetyModifier.setRevertData(reason);

        ExecuteTreasuryRoleTransactions.Write[] memory writes =
            new ExecuteTreasuryRoleTransactions.Write[](2);
        writes[0] = _policyWrite();
        writes[1] = ExecuteTreasuryRoleTransactions.Write(
            address(safetyModifier), GOVERNANCE_ROLE, target, hex"12345678"
        );

        vm.prank(executor);
        vm.expectRevert(reason);
        executeTreasuryRoleTransactions.applyMotion(_callData(0, 0, writes));
    }

    function test_RevertWhen_ModifierReturnsFalse() external {
        ordersModifier.setReturnValue(false);

        vm.prank(executor);
        vm.expectRevert("WRITE_FAILED");
        executeTreasuryRoleTransactions.applyMotion(_callData(0, 0, _single(_actionWrite())));
    }

    function test_RevertWhen_ModifierHasNoCode() external {
        address codeless = makeAddr("codeless");
        address[4] memory modifiers = _modifiers();
        modifiers[2] = codeless;
        executeTreasuryRoleTransactions = new ExecuteTreasuryRoleTransactions(_config(modifiers));

        ExecuteTreasuryRoleTransactions.Write memory write =
            ExecuteTreasuryRoleTransactions.Write(codeless, PAYOUT_ROLE, target, hex"12345678");

        vm.prank(executor);
        vm.expectRevert(bytes(""));
        executeTreasuryRoleTransactions.applyMotion(_callData(0, 0, _single(write)));
    }

    // --- raiseCounter ---

    function test_RaisesCounterAsEmergencySafe() external {
        vm.expectEmit(address(executeTreasuryRoleTransactions));
        emit CounterRaised(1, emergencySafe);

        vm.prank(emergencySafe);
        executeTreasuryRoleTransactions.raiseCounter();

        assertEq(executeTreasuryRoleTransactions.counter(), 1, "counter");
    }

    function test_RaisesCounterAsVoting() external {
        vm.expectEmit(address(executeTreasuryRoleTransactions));
        emit CounterRaised(1, voting);

        vm.prank(voting);
        executeTreasuryRoleTransactions.raiseCounter();

        assertEq(executeTreasuryRoleTransactions.counter(), 1, "counter");
    }

    function test_RaisesCounterOnEachCall() external {
        vm.prank(emergencySafe);
        executeTreasuryRoleTransactions.raiseCounter();

        vm.prank(voting);
        executeTreasuryRoleTransactions.raiseCounter();

        assertEq(executeTreasuryRoleTransactions.counter(), 2, "counter");
    }

    function test_RevertWhen_RaiseCounterCallerIsNotAllowed() external {
        address[3] memory callers = [trustedCaller, executor, stranger];

        for (uint256 i; i < callers.length; ++i) {
            vm.prank(callers[i]);
            vm.expectRevert("NOT_ALLOWED_TO_RAISE_COUNTER");
            executeTreasuryRoleTransactions.raiseCounter();
        }
    }

    // --- decodeEVMScriptCallData, addressBook ---

    function test_DecodesEVMScriptCallData() external view {
        ExecuteTreasuryRoleTransactions.Write[] memory writes =
            new ExecuteTreasuryRoleTransactions.Write[](2);
        writes[0] = _policyWrite();
        writes[1] = _actionWrite();

        (
            uint256 motionCounter,
            uint256 motionPolicyVersion,
            ExecuteTreasuryRoleTransactions.Write[] memory decoded
        ) = executeTreasuryRoleTransactions.decodeEVMScriptCallData(_callData(3, 5, writes));

        assertEq(motionCounter, 3, "motionCounter");
        assertEq(motionPolicyVersion, 5, "motionPolicyVersion");
        assertEq(decoded.length, 2, "writes");

        for (uint256 i; i < 2; ++i) {
            assertEq(decoded[i].modifier_, writes[i].modifier_, "modifier_");
            assertEq(decoded[i].role, writes[i].role, "role");
            assertEq(decoded[i].to, writes[i].to, "to");
            assertEq(decoded[i].data, writes[i].data, "data");
        }
    }

    function test_RevertWhen_DecodedCallDataIsMalformed() external {
        vm.expectRevert(bytes(""));
        executeTreasuryRoleTransactions.decodeEVMScriptCallData(hex"00");
    }

    function test_ReturnsAddressBook() external view {
        bytes memory addressBook = executeTreasuryRoleTransactions.addressBook();

        assertEq(
            addressBook,
            abi.encodePacked(
                address(executeTreasuryRoleTransactions), bytes4(keccak256("applyMotion(bytes)"))
            ),
            "addressBook"
        );
    }

    // --- helpers ---

    function _modifiers() private view returns (address[4] memory) {
        return [
            address(operatorModifier),
            address(safetyModifier),
            address(ordersModifier),
            address(firstLossModifier)
        ];
    }

    function _config() private view returns (ExecuteTreasuryRoleTransactions.Config memory) {
        return _config(_modifiers());
    }

    function _config(address[4] memory modifiers)
        private
        view
        returns (ExecuteTreasuryRoleTransactions.Config memory)
    {
        return ExecuteTreasuryRoleTransactions.Config({
            trustedCaller: trustedCaller,
            easyTrack: address(easyTrack),
            emergencySafe: emergencySafe,
            voting: voting,
            operatorModifier: modifiers[0],
            safetyModifier: modifiers[1],
            ordersModifier: modifiers[2],
            firstLossModifier: modifiers[3]
        });
    }

    /// @dev A policy write, whose target is a modifier
    function _policyWrite() private view returns (ExecuteTreasuryRoleTransactions.Write memory) {
        return ExecuteTreasuryRoleTransactions.Write(
            address(operatorModifier),
            GOVERNANCE_ROLE,
            address(operatorModifier),
            abi.encodeWithSignature("scopeTarget(bytes32,address)", keccak256("operator"), target)
        );
    }

    /// @dev An action write, whose target is a plain account
    function _actionWrite() private view returns (ExecuteTreasuryRoleTransactions.Write memory) {
        return ExecuteTreasuryRoleTransactions.Write(
            address(ordersModifier),
            PAYOUT_ROLE,
            target,
            abi.encodeWithSignature("transfer(address,uint256)", stranger, 1 ether)
        );
    }

    function _actionThenPolicy()
        private
        view
        returns (ExecuteTreasuryRoleTransactions.Write[] memory writes)
    {
        writes = new ExecuteTreasuryRoleTransactions.Write[](2);
        writes[0] = _actionWrite();
        writes[1] = _policyWrite();
    }

    function _single(ExecuteTreasuryRoleTransactions.Write memory write)
        private
        pure
        returns (ExecuteTreasuryRoleTransactions.Write[] memory writes)
    {
        writes = new ExecuteTreasuryRoleTransactions.Write[](1);
        writes[0] = write;
    }

    function _callData(
        uint256 motionCounter,
        uint256 motionPolicyVersion,
        ExecuteTreasuryRoleTransactions.Write[] memory writes
    ) private pure returns (bytes memory) {
        return abi.encode(motionCounter, motionPolicyVersion, writes);
    }

    function _applyMotionScript(bytes memory callData) private view returns (bytes memory) {
        return EVMScripts.encodeCallScript(
            address(executeTreasuryRoleTransactions),
            abi.encodeWithSelector(ExecuteTreasuryRoleTransactions.applyMotion.selector, callData)
        );
    }
}
