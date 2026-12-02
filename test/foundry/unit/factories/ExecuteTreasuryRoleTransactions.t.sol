// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.6;

import {Test, Vm} from "forge-std/Test.sol";
import {
    ExecuteTreasuryRoleTransactions
} from "contracts/EVMScriptFactories/ExecuteTreasuryRoleTransactions.sol";
import {RolesStub} from "test/foundry/unit/stubs/RolesStub.sol";

contract ExecuteTreasuryRoleTransactionsTest is Test {
    event CounterRaised(uint256 counter, address by);
    event PolicyVersionSet(uint256 version);
    event ExecTransactionWithRole(
        address to, uint256 value, bytes data, uint8 operation, bytes32 roleKey, bool shouldRevert
    );

    uint256 internal constant MAX_WRITES = 64;

    bytes32 internal constant GOVERNANCE_ROLE = keccak256("governance");
    bytes32 internal constant PAYOUT_ROLE = keccak256("payout");

    address internal trustedCaller = makeAddr("trustedCaller");
    address internal executor = makeAddr("executor");
    address internal emergencySafe = makeAddr("emergencySafe");
    address internal voting = makeAddr("voting");
    address internal stranger = makeAddr("stranger");
    address internal target = makeAddr("target");

    RolesStub internal operatorModifier;
    RolesStub internal safetyModifier;
    RolesStub internal ordersModifier;
    RolesStub internal firstLossModifier;

    ExecuteTreasuryRoleTransactions internal factory;

    function setUp() public {
        operatorModifier = new RolesStub();
        safetyModifier = new RolesStub();
        ordersModifier = new RolesStub();
        firstLossModifier = new RolesStub();

        factory = new ExecuteTreasuryRoleTransactions(_config());

        vm.label(address(operatorModifier), "operatorModifier");
        vm.label(address(safetyModifier), "safetyModifier");
        vm.label(address(ordersModifier), "ordersModifier");
        vm.label(address(firstLossModifier), "firstLossModifier");
        vm.label(address(factory), "executeTreasuryRoleTransactions");
    }

    // --- constructor ---

    function test_SetsInitialState() external view {
        assertEq(factory.trustedCaller(), trustedCaller, "trustedCaller");
        assertEq(factory.evmScriptExecutor(), executor, "executor");
        assertEq(factory.emergencySafe(), emergencySafe, "emergencySafe");
        assertEq(factory.voting(), voting, "voting");
        assertEq(factory.operatorModifier(), address(operatorModifier), "operatorModifier");
        assertEq(factory.safetyModifier(), address(safetyModifier), "safetyModifier");
        assertEq(factory.ordersModifier(), address(ordersModifier), "ordersModifier");
        assertEq(factory.firstLossModifier(), address(firstLossModifier), "firstLossModifier");
        assertEq(factory.MAX_WRITES(), MAX_WRITES, "MAX_WRITES");
        assertEq(factory.counter(), 0, "counter");
        assertEq(factory.policyVersion(), 0, "policyVersion");
    }

    function test_RevertWhen_TrustedCallerIsZero() external {
        ExecuteTreasuryRoleTransactions.Config memory config = _config();
        config.trustedCaller = address(0);

        vm.expectRevert("TRUSTED_CALLER_IS_ZERO_ADDRESS");
        new ExecuteTreasuryRoleTransactions(config);
    }

    function test_RevertWhen_ExecutorIsZero() external {
        ExecuteTreasuryRoleTransactions.Config memory config = _config();
        config.evmScriptExecutor = address(0);

        vm.expectRevert("ZERO_ADDRESS");
        new ExecuteTreasuryRoleTransactions(config);
    }

    function test_RevertWhen_EmergencySafeIsZero() external {
        ExecuteTreasuryRoleTransactions.Config memory config = _config();
        config.emergencySafe = address(0);

        vm.expectRevert("ZERO_ADDRESS");
        new ExecuteTreasuryRoleTransactions(config);
    }

    function test_RevertWhen_VotingIsZero() external {
        ExecuteTreasuryRoleTransactions.Config memory config = _config();
        config.voting = address(0);

        vm.expectRevert("ZERO_ADDRESS");
        new ExecuteTreasuryRoleTransactions(config);
    }

    function test_RevertWhen_OperatorModifierIsZero() external {
        ExecuteTreasuryRoleTransactions.Config memory config = _config();
        config.operatorModifier = address(0);

        vm.expectRevert("ZERO_ADDRESS");
        new ExecuteTreasuryRoleTransactions(config);
    }

    function test_RevertWhen_SafetyModifierIsZero() external {
        ExecuteTreasuryRoleTransactions.Config memory config = _config();
        config.safetyModifier = address(0);

        vm.expectRevert("ZERO_ADDRESS");
        new ExecuteTreasuryRoleTransactions(config);
    }

    function test_RevertWhen_OrdersModifierIsZero() external {
        ExecuteTreasuryRoleTransactions.Config memory config = _config();
        config.ordersModifier = address(0);

        vm.expectRevert("ZERO_ADDRESS");
        new ExecuteTreasuryRoleTransactions(config);
    }

    function test_RevertWhen_FirstLossModifierIsZero() external {
        ExecuteTreasuryRoleTransactions.Config memory config = _config();
        config.firstLossModifier = address(0);

        vm.expectRevert("ZERO_ADDRESS");
        new ExecuteTreasuryRoleTransactions(config);
    }

    /// @dev Each of the six pairs of modifiers, the second set to the first
    function test_RevertWhen_ModifiersAreNotDistinct() external {
        for (uint256 i = 0; i < 4; i++) {
            for (uint256 j = i + 1; j < 4; j++) {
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
        bytes memory call = abi.encodeWithSignature("applyMotion(bytes)", callData);

        bytes memory evmScript = factory.createEVMScript(trustedCaller, callData);

        assertEq(
            evmScript,
            abi.encodePacked(bytes4(0x00000001), address(factory), uint32(call.length), call),
            "evmScript"
        );
    }

    function test_AcceptsMaxWrites() external view {
        ExecuteTreasuryRoleTransactions.Write[] memory writes =
            new ExecuteTreasuryRoleTransactions.Write[](MAX_WRITES);
        for (uint256 i = 0; i < writes.length; i++) {
            writes[i] = _actionWrite();
        }
        bytes memory callData = _callData(0, 0, writes);
        bytes memory call = abi.encodeWithSignature("applyMotion(bytes)", callData);

        assertEq(
            factory.createEVMScript(trustedCaller, callData),
            abi.encodePacked(bytes4(0x00000001), address(factory), uint32(call.length), call),
            "evmScript"
        );
    }

    function test_RevertWhen_CreatorIsNotTrusted() external {
        vm.expectRevert("CALLER_IS_FORBIDDEN");
        factory.createEVMScript(stranger, _callData(0, 0, _single(_actionWrite())));
    }

    function test_RevertWhen_NoWrites() external {
        vm.expectRevert("NO_WRITES");
        factory.createEVMScript(
            trustedCaller, _callData(0, 0, new ExecuteTreasuryRoleTransactions.Write[](0))
        );
    }

    function test_RevertWhen_TooManyWrites() external {
        ExecuteTreasuryRoleTransactions.Write[] memory writes =
            new ExecuteTreasuryRoleTransactions.Write[](MAX_WRITES + 1);
        for (uint256 i = 0; i < writes.length; i++) {
            writes[i] = _actionWrite();
        }

        vm.expectRevert("TOO_MANY_WRITES");
        factory.createEVMScript(trustedCaller, _callData(0, 0, writes));
    }

    function test_RevertWhen_ModifierIsUnknown() external {
        ExecuteTreasuryRoleTransactions.Write[] memory writes =
            new ExecuteTreasuryRoleTransactions.Write[](2);
        writes[0] = _actionWrite();
        writes[1] =
            ExecuteTreasuryRoleTransactions.Write(stranger, PAYOUT_ROLE, target, hex"12345678");

        vm.expectRevert("UNKNOWN_MODIFIER");
        factory.createEVMScript(trustedCaller, _callData(0, 0, writes));
    }

    function test_RevertWhen_CounterIsStaleAtCreation() external {
        vm.prank(emergencySafe);
        factory.raiseCounter();

        vm.expectRevert("STALE_COUNTER");
        factory.createEVMScript(trustedCaller, _callData(0, 0, _single(_actionWrite())));

        vm.expectRevert("STALE_COUNTER");
        factory.createEVMScript(trustedCaller, _callData(2, 0, _single(_actionWrite())));
    }

    /// @dev A write whose target is any of the four modifiers states the policy version, also
    /// when it goes through another modifier
    function test_RevertWhen_PolicyVersionIsStaleAtCreation() external {
        address[4] memory modifiers = _modifiers();
        for (uint256 i = 0; i < 4; i++) {
            ExecuteTreasuryRoleTransactions.Write memory write =
                ExecuteTreasuryRoleTransactions.Write(
                    address(operatorModifier), GOVERNANCE_ROLE, modifiers[i], hex"12345678"
                );

            vm.expectRevert("STALE_POLICY_VERSION");
            factory.createEVMScript(trustedCaller, _callData(0, 1, _single(write)));
        }
    }

    /// @dev The policy write comes after an action, so the policy version is not taken from the
    /// first write alone
    function test_RevertWhen_PolicyVersionIsStaleAndPolicyWriteIsNotFirst() external {
        bytes memory callData = _callData(0, 1, _actionThenPolicy());

        vm.expectRevert("STALE_POLICY_VERSION");
        factory.createEVMScript(trustedCaller, callData);

        vm.prank(executor);
        vm.expectRevert("STALE_POLICY_VERSION");
        factory.applyMotion(callData);
    }

    function test_AcceptsAnyPolicyVersionForActions() external view {
        bytes memory callData = _callData(0, 7, _single(_actionWrite()));
        bytes memory call = abi.encodeWithSignature("applyMotion(bytes)", callData);

        assertEq(
            factory.createEVMScript(trustedCaller, callData),
            abi.encodePacked(bytes4(0x00000001), address(factory), uint32(call.length), call),
            "evmScript"
        );
    }

    function test_RevertWhen_CallDataIsMalformed() external {
        vm.expectRevert(bytes(""));
        factory.createEVMScript(trustedCaller, hex"00");
    }

    // --- applyMotion ---

    function test_AppliesWritesInOrder() external {
        ExecuteTreasuryRoleTransactions.Write[] memory writes =
            new ExecuteTreasuryRoleTransactions.Write[](2);
        writes[0] = _policyWrite();
        writes[1] = _actionWrite();
        bytes memory callData = _callData(0, 0, writes);

        vm.expectEmit(address(factory));
        emit PolicyVersionSet(1);
        vm.expectEmit(address(operatorModifier));
        emit ExecTransactionWithRole(
            address(operatorModifier), 0, writes[0].data, 0, GOVERNANCE_ROLE, true
        );
        vm.expectEmit(address(ordersModifier));
        emit ExecTransactionWithRole(target, 0, writes[1].data, 0, PAYOUT_ROLE, true);

        vm.prank(executor);
        factory.applyMotion(callData);

        assertEq(factory.policyVersion(), 1, "policyVersion");
        assertEq(operatorModifier.callsCount(), 1, "operatorModifier calls");
        assertEq(ordersModifier.callsCount(), 1, "ordersModifier calls");
    }

    function test_ActionLeavesPolicyVersion() external {
        vm.recordLogs();

        vm.prank(executor);
        factory.applyMotion(_callData(0, 0, _single(_actionWrite())));

        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 1, "only the modifier logs");
        assertEq(logs[0].emitter, address(ordersModifier), "emitter");
        assertEq(factory.policyVersion(), 0, "policyVersion");
    }

    function test_PolicyWriteAfterActionBumpsPolicyVersion() external {
        vm.prank(executor);
        factory.applyMotion(_callData(0, 0, _actionThenPolicy()));

        assertEq(factory.policyVersion(), 1, "policyVersion");
    }

    function test_RevertWhen_ApplyMotionNamesUnknownModifier() external {
        ExecuteTreasuryRoleTransactions.Write memory write =
            ExecuteTreasuryRoleTransactions.Write(stranger, PAYOUT_ROLE, target, hex"12345678");

        vm.prank(executor);
        vm.expectRevert("UNKNOWN_MODIFIER");
        factory.applyMotion(_callData(0, 0, _single(write)));
    }

    function test_RevertWhen_ApplyMotionCallerIsNotExecutor() external {
        bytes memory callData = _callData(0, 0, _single(_actionWrite()));
        address[4] memory callers = [trustedCaller, emergencySafe, voting, stranger];

        for (uint256 i = 0; i < callers.length; i++) {
            vm.prank(callers[i]);
            vm.expectRevert("ONLY_EVM_SCRIPT_EXECUTOR");
            factory.applyMotion(callData);
        }
    }

    function test_RevertWhen_CounterIsStaleAtApply() external {
        bytes memory callData = _callData(0, 0, _single(_actionWrite()));
        factory.createEVMScript(trustedCaller, callData);

        vm.prank(voting);
        factory.raiseCounter();

        vm.prank(executor);
        vm.expectRevert("STALE_COUNTER");
        factory.applyMotion(callData);
    }

    /// @dev Two policy motions created at the same version: the second fails once the first is
    /// applied, and an action created at the old version still applies
    function test_RevertWhen_PolicyVersionIsStaleAtApply() external {
        bytes memory first = _callData(0, 0, _single(_policyWrite()));
        bytes memory second = _callData(0, 0, _single(_policyWrite()));
        bytes memory action = _callData(0, 0, _single(_actionWrite()));

        vm.startPrank(executor);
        factory.applyMotion(first);

        vm.expectRevert("STALE_POLICY_VERSION");
        factory.applyMotion(second);

        factory.applyMotion(action);
        vm.stopPrank();

        assertEq(factory.policyVersion(), 1, "policyVersion");
        assertEq(ordersModifier.callsCount(), 1, "the action applied");
    }

    function test_RevertWhen_ModifierReverts() external {
        bytes memory reason = abi.encodeWithSignature(
            "ConditionViolation(uint8,bytes32)", uint8(4), keccak256("key")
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
        factory.applyMotion(_callData(0, 0, writes));
    }

    function test_RevertWhen_ModifierReturnsFalse() external {
        ordersModifier.setReturnValue(false);

        vm.prank(executor);
        vm.expectRevert("WRITE_FAILED");
        factory.applyMotion(_callData(0, 0, _single(_actionWrite())));
    }

    function test_RevertWhen_ModifierHasNoCode() external {
        address codeless = makeAddr("codeless");
        address[4] memory modifiers = _modifiers();
        modifiers[2] = codeless;
        factory = new ExecuteTreasuryRoleTransactions(_config(modifiers));

        ExecuteTreasuryRoleTransactions.Write memory write =
            ExecuteTreasuryRoleTransactions.Write(codeless, PAYOUT_ROLE, target, hex"12345678");

        vm.prank(executor);
        vm.expectRevert(bytes(""));
        factory.applyMotion(_callData(0, 0, _single(write)));
    }

    // --- raiseCounter ---

    function test_RaisesCounter() external {
        vm.expectEmit(address(factory));
        emit CounterRaised(1, emergencySafe);
        vm.prank(emergencySafe);
        factory.raiseCounter();

        assertEq(factory.counter(), 1, "counter after the emergency Safe");

        vm.expectEmit(address(factory));
        emit CounterRaised(2, voting);
        vm.prank(voting);
        factory.raiseCounter();

        assertEq(factory.counter(), 2, "counter after Voting");
    }

    function test_RevertWhen_RaiseCounterCallerIsNotAllowed() external {
        address[3] memory callers = [trustedCaller, executor, stranger];

        for (uint256 i = 0; i < callers.length; i++) {
            vm.prank(callers[i]);
            vm.expectRevert("NOT_ALLOWED_TO_RAISE_COUNTER");
            factory.raiseCounter();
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
        ) = factory.decodeEVMScriptCallData(_callData(3, 5, writes));

        assertEq(motionCounter, 3, "motionCounter");
        assertEq(motionPolicyVersion, 5, "motionPolicyVersion");
        assertEq(decoded.length, 2, "writes");
        for (uint256 i = 0; i < 2; i++) {
            assertEq(decoded[i].modifier_, writes[i].modifier_, "modifier_");
            assertEq(decoded[i].role, writes[i].role, "role");
            assertEq(decoded[i].to, writes[i].to, "to");
            assertEq(decoded[i].data, writes[i].data, "data");
        }
    }

    function test_RevertWhen_DecodedCallDataIsMalformed() external {
        vm.expectRevert(bytes(""));
        factory.decodeEVMScriptCallData(hex"00");
    }

    function test_AddressBook() external view {
        bytes memory book = factory.addressBook();

        assertEq(book.length, 24, "length");
        assertEq(
            book,
            abi.encodePacked(address(factory), bytes4(keccak256("applyMotion(bytes)"))),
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
            evmScriptExecutor: executor,
            emergencySafe: emergencySafe,
            voting: voting,
            operatorModifier: modifiers[0],
            safetyModifier: modifiers[1],
            ordersModifier: modifiers[2],
            firstLossModifier: modifiers[3]
        });
    }

    /// @dev A permission write: its target is a modifier
    function _policyWrite() private view returns (ExecuteTreasuryRoleTransactions.Write memory) {
        return ExecuteTreasuryRoleTransactions.Write(
            address(operatorModifier),
            GOVERNANCE_ROLE,
            address(operatorModifier),
            abi.encodeWithSignature("scopeTarget(bytes32,address)", keccak256("operator"), target)
        );
    }

    /// @dev An action: its target is no modifier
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
}
