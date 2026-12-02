// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity ^0.8.25;

import {
    DeployExecuteTreasuryRoleTransactions
} from "script/DeployExecuteTreasuryRoleTransactions.s.sol";
import {EasyTrackScenarioBase} from "test/foundry/helpers/EasyTrackScenarioBase.sol";
import {
    IERC20,
    IModuleProxyFactory,
    IRoles,
    ISafe,
    ISafeProxyFactory
} from "test/foundry/interfaces/External.sol";
import {IExecuteTreasuryRoleTransactions} from "test/foundry/interfaces/Factories.sol";

/// @notice A fresh `ExecuteTreasuryRoleTransactions` from the `forge build` artifacts, registered
///         in the deployed Easy Track. It writes through a Zodiac Roles v2 modifier of a fresh
///         Safe v1.5.0, both deployed from the mainnet singletons, where its role allows one
///         call: the Safe's DAI approval. Skipped on a chain without these singletons.
contract ExecuteTreasuryRoleTransactionsFreshFactoryTest is EasyTrackScenarioBase {
    address internal constant SAFE_SINGLETON = 0xFf51A5898e281Db6DfC7855790607438dF2ca44b;
    address internal constant SAFE_PROXY_FACTORY = 0x14F2982D601c9458F93bd70B218933A6f8165e7b;
    address internal constant ROLES_MASTERCOPY = 0xF2964CE6161ce0e75964Fe7927cE114cb0B283D5;
    address internal constant MODULE_PROXY_FACTORY = 0x000000000000aDdB49795b0f9bA5BC298cDda236;

    bytes32 internal constant PAYOUT_ROLE = keccak256("payout");
    bytes32 internal constant GOVERNANCE_ROLE = keccak256("governance");

    /// @dev The error Roles v2 reverts with when the role's policy refuses a call
    bytes4 internal constant CONDITION_VIOLATION =
        bytes4(keccak256("ConditionViolation(uint8,bytes32)"));
    /// @dev Roles v2 `Status.FunctionNotAllowed`, with the refused selector as the info
    uint8 internal constant FUNCTION_NOT_ALLOWED = 3;

    /// @dev Roles v2 `ExecutionOptions.None`: neither value nor delegatecall
    uint8 internal constant EXECUTION_OPTIONS_NONE = 0;

    uint256 internal constant APPROVAL = 1000e18;
    uint256 internal constant SAFE_DAI = 500e18;
    uint256 internal constant TRANSFER_AMOUNT = 100e18;

    IExecuteTreasuryRoleTransactions internal factory;
    ISafe internal safe;
    IRoles internal roles;
    IERC20 internal dai;

    address internal safeOwner = makeAddr("safeOwner");
    address internal emergencySafe = makeAddr("emergencySafe");
    address internal spender = makeAddr("spender");

    function setUp() public {
        _forkAndInitialize();

        vm.skip(
            SAFE_SINGLETON.code.length == 0 || ROLES_MASTERCOPY.code.length == 0,
            "no Safe v1.5.0 or Zodiac Roles v2 singleton on this chain"
        );

        creator = makeAddr("trustedCaller");
        dai = IERC20(config.dai);

        safe = _deploySafe();
        roles = _deployRoles();

        DeployExecuteTreasuryRoleTransactions script = new DeployExecuteTreasuryRoleTransactions();
        DeployExecuteTreasuryRoleTransactions.Config memory factoryConfig =
            DeployExecuteTreasuryRoleTransactions.Config({
                trustedCaller: creator,
                evmScriptExecutor: evmScriptExecutor,
                emergencySafe: emergencySafe,
                voting: _voting(),
                operatorModifier: address(roles),
                safetyModifier: makeAddr("safetyModifier"),
                ordersModifier: makeAddr("ordersModifier"),
                firstLossModifier: makeAddr("firstLossModifier")
            });
        factory = IExecuteTreasuryRoleTransactions(script.deploy(factoryConfig));
        evmScriptFactory = address(factory);

        assertEq(factory.trustedCaller(), factoryConfig.trustedCaller, "trustedCaller");
        assertEq(factory.evmScriptExecutor(), factoryConfig.evmScriptExecutor, "evmScriptExecutor");
        assertEq(factory.emergencySafe(), factoryConfig.emergencySafe, "emergencySafe");
        assertEq(factory.voting(), factoryConfig.voting, "voting");
        assertEq(factory.operatorModifier(), factoryConfig.operatorModifier, "operatorModifier");
        assertEq(factory.safetyModifier(), factoryConfig.safetyModifier, "safetyModifier");
        assertEq(factory.ordersModifier(), factoryConfig.ordersModifier, "ordersModifier");
        assertEq(factory.firstLossModifier(), factoryConfig.firstLossModifier, "firstLossModifier");

        _allowApprovalToFactory();

        _registerFactory(evmScriptFactory, factory.addressBook());
    }

    function testFork_MotionApprovesThroughTheModifier() external {
        bytes memory callData = _callData(_single(_approveWrite()));

        uint256 motionId = _createMotion(callData);

        assertEq(dai.allowance(address(safe), spender), 0, "allowance before enactment");

        _enactMotion(motionId, callData);

        assertEq(dai.allowance(address(safe), spender), APPROVAL, "allowance after enactment");
        assertEq(factory.policyVersion(), 0, "an action leaves the policy version");
    }

    function testFork_RevertWhen_CounterIsRaisedWhileMotionIsOpen() external {
        bytes memory callData = _callData(_single(_approveWrite()));

        uint256 motionId = _createMotion(callData);

        vm.prank(emergencySafe);
        factory.raiseCounter();

        _passMotionDuration();

        vm.prank(stranger);
        vm.expectRevert("STALE_COUNTER");
        easyTrack.enactMotion(motionId, callData);

        assertEq(dai.allowance(address(safe), spender), 0, "allowance after the failed enactment");
    }

    /// @dev The role's policy refuses a DAI transfer. Easy Track accepts the motion, because the
    ///      factory checks no content, and the modifier refuses it at enactment
    function testFork_RevertWhen_ModifierRefusesWrite() external {
        deal(address(dai), address(safe), SAFE_DAI);
        bytes memory callData = _callData(_single(_transferWrite()));

        uint256 motionId = _createMotion(callData);

        _enactRefused(motionId, callData);

        assertEq(dai.balanceOf(address(safe)), SAFE_DAI, "Safe balance");
        assertEq(dai.balanceOf(spender), 0, "spender balance");
    }

    /// @dev An allowed approval and a refused transfer in one motion: nothing of it stays
    function testFork_RevertWhen_ModifierRefusesOneWriteOfMotion() external {
        deal(address(dai), address(safe), SAFE_DAI);
        IExecuteTreasuryRoleTransactions.Write[] memory writes =
            new IExecuteTreasuryRoleTransactions.Write[](2);
        writes[0] = _approveWrite();
        writes[1] = _transferWrite();
        bytes memory callData = _callData(writes);

        uint256 motionId = _createMotion(callData);

        _enactRefused(motionId, callData);

        assertEq(dai.allowance(address(safe), spender), 0, "allowance");
        assertEq(dai.balanceOf(address(safe)), SAFE_DAI, "Safe balance");
    }

    /// @dev Two motions that write on the modifier, created at the same policy version: the
    ///      first allows the DAI transfer, the second would revoke it. The second fails once the
    ///      first is enacted. A transfer motion created at the old version still enacts, under the
    ///      permission the first motion wrote.
    function testFork_RevertWhen_PolicyVersionIsStaleAtEnactment() external {
        _allowPolicyWritesToFactory();
        deal(address(dai), address(safe), SAFE_DAI);

        bytes memory allow = _callData(
            _single(
                _policyWrite(
                    abi.encodeCall(
                        IRoles.allowFunction,
                        (
                            PAYOUT_ROLE,
                            address(dai),
                            IERC20.transfer.selector,
                            EXECUTION_OPTIONS_NONE
                        )
                    )
                )
            )
        );
        bytes memory revoke = _callData(
            _single(
                _policyWrite(
                    abi.encodeCall(
                        IRoles.revokeFunction, (PAYOUT_ROLE, address(dai), IERC20.transfer.selector)
                    )
                )
            )
        );
        bytes memory action = _callData(_single(_transferWrite()));

        uint256 allowId = _createMotion(allow);
        uint256 revokeId = _createMotion(revoke);
        uint256 actionId = _createMotion(action);

        _passMotionDuration();

        vm.startPrank(stranger);
        easyTrack.enactMotion(allowId, allow);

        assertEq(factory.policyVersion(), 1, "policyVersion after the first motion");

        vm.expectRevert("STALE_POLICY_VERSION");
        easyTrack.enactMotion(revokeId, revoke);

        easyTrack.enactMotion(actionId, action);
        vm.stopPrank();

        assertEq(factory.policyVersion(), 1, "an action leaves the policy version");
        assertEq(dai.balanceOf(spender), TRANSFER_AMOUNT, "the transfer the first motion allowed");
        assertEq(dai.balanceOf(address(safe)), SAFE_DAI - TRANSFER_AMOUNT, "Safe balance");
    }

    /// @dev A Safe with one owner and no fallback handler
    function _deploySafe() private returns (ISafe) {
        address[] memory owners = new address[](1);
        owners[0] = safeOwner;

        bytes memory initializer = abi.encodeCall(
            ISafe.setup, (owners, 1, address(0), "", address(0), address(0), 0, payable(address(0)))
        );

        return ISafe(
            ISafeProxyFactory(SAFE_PROXY_FACTORY)
                .createProxyWithNonce(SAFE_SINGLETON, initializer, 0)
        );
    }

    /// @dev A Roles modifier with the Safe as owner, avatar and target, enabled as a Safe module
    function _deployRoles() private returns (IRoles deployed) {
        bytes memory initializer =
            abi.encodeCall(IRoles.setUp, (abi.encode(address(safe), address(safe), address(safe))));

        deployed = IRoles(
            IModuleProxyFactory(MODULE_PROXY_FACTORY).deployModule(ROLES_MASTERCOPY, initializer, 0)
        );

        _execBySafe(address(safe), abi.encodeCall(ISafe.enableModule, (address(deployed))));

        assertTrue(safe.isModuleEnabled(address(deployed)), "setup: the modifier is a Safe module");
    }

    /// @dev The factory takes the role, which allows the Safe's DAI `approve` and nothing else
    function _allowApprovalToFactory() private {
        bytes32[] memory roleKeys = new bytes32[](1);
        roleKeys[0] = PAYOUT_ROLE;
        bool[] memory memberOf = new bool[](1);
        memberOf[0] = true;

        _execBySafe(
            address(roles),
            abi.encodeCall(IRoles.assignRoles, (address(factory), roleKeys, memberOf))
        );
        _execBySafe(address(roles), abi.encodeCall(IRoles.scopeTarget, (PAYOUT_ROLE, address(dai))));
        _execBySafe(
            address(roles),
            abi.encodeCall(
                IRoles.allowFunction,
                (PAYOUT_ROLE, address(dai), IERC20.approve.selector, EXECUTION_OPTIONS_NONE)
            )
        );

        assertTrue(roles.isModuleEnabled(address(factory)), "setup: the factory is a module");
    }

    /// @dev A Safe transaction from its owner, with the owner's pre-validated signature (v = 1)
    function _execBySafe(address to, bytes memory data) private {
        bytes memory signature = abi.encodePacked(uint256(uint160(safeOwner)), uint256(0), uint8(1));

        vm.prank(safeOwner);
        bool success = safe.execTransaction(
            to, 0, data, 0, 0, 0, 0, address(0), payable(address(0)), signature
        );

        assertTrue(success, "setup: Safe transaction");
    }

    /// @dev The factory also takes a role that may allow and revoke functions on the modifier
    ///      itself, so its motions can write the modifier's policy
    function _allowPolicyWritesToFactory() private {
        bytes32[] memory roleKeys = new bytes32[](1);
        roleKeys[0] = GOVERNANCE_ROLE;
        bool[] memory memberOf = new bool[](1);
        memberOf[0] = true;

        _execBySafe(
            address(roles),
            abi.encodeCall(IRoles.assignRoles, (address(factory), roleKeys, memberOf))
        );
        _execBySafe(
            address(roles), abi.encodeCall(IRoles.scopeTarget, (GOVERNANCE_ROLE, address(roles)))
        );
        _execBySafe(
            address(roles),
            abi.encodeCall(
                IRoles.allowFunction,
                (
                    GOVERNANCE_ROLE,
                    address(roles),
                    IRoles.allowFunction.selector,
                    EXECUTION_OPTIONS_NONE
                )
            )
        );
        _execBySafe(
            address(roles),
            abi.encodeCall(
                IRoles.allowFunction,
                (
                    GOVERNANCE_ROLE,
                    address(roles),
                    IRoles.revokeFunction.selector,
                    EXECUTION_OPTIONS_NONE
                )
            )
        );
    }

    /// @dev The enactment fails with the modifier's refusal of the DAI transfer
    function _enactRefused(uint256 motionId, bytes memory callData) private {
        _passMotionDuration();

        vm.prank(stranger);
        vm.expectRevert(
            abi.encodeWithSelector(
                CONDITION_VIOLATION, FUNCTION_NOT_ALLOWED, bytes32(IERC20.transfer.selector)
            )
        );
        easyTrack.enactMotion(motionId, callData);
    }

    function _callData(IExecuteTreasuryRoleTransactions.Write[] memory writes)
        private
        view
        returns (bytes memory)
    {
        return abi.encode(factory.counter(), factory.policyVersion(), writes);
    }

    function _single(IExecuteTreasuryRoleTransactions.Write memory write)
        private
        pure
        returns (IExecuteTreasuryRoleTransactions.Write[] memory writes)
    {
        writes = new IExecuteTreasuryRoleTransactions.Write[](1);
        writes[0] = write;
    }

    /// @dev The Safe approves `spender` for APPROVAL DAI, which the payout role allows
    function _approveWrite() private view returns (IExecuteTreasuryRoleTransactions.Write memory) {
        return IExecuteTreasuryRoleTransactions.Write({
            modifier_: address(roles),
            role: PAYOUT_ROLE,
            to: address(dai),
            data: abi.encodeCall(IERC20.approve, (spender, APPROVAL))
        });
    }

    /// @dev The Safe sends `spender` TRANSFER_AMOUNT DAI, which the payout role does not allow
    function _transferWrite() private view returns (IExecuteTreasuryRoleTransactions.Write memory) {
        return IExecuteTreasuryRoleTransactions.Write({
            modifier_: address(roles),
            role: PAYOUT_ROLE,
            to: address(dai),
            data: abi.encodeCall(IERC20.transfer, (spender, TRANSFER_AMOUNT))
        });
    }

    /// @dev A write on the modifier itself, as the governance role
    function _policyWrite(bytes memory data)
        private
        view
        returns (IExecuteTreasuryRoleTransactions.Write memory)
    {
        return IExecuteTreasuryRoleTransactions.Write({
            modifier_: address(roles), role: GOVERNANCE_ROLE, to: address(roles), data: data
        });
    }
}
