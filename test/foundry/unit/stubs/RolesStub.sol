// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.6;

import {
    ExecuteTreasuryRoleTransactions
} from "contracts/EVMScriptFactories/ExecuteTreasuryRoleTransactions.sol";

/// @notice Stands in for a Zodiac Roles v2 modifier that `ExecuteTreasuryRoleTransactions`
/// writes through
/// @dev Keeps only `execTransactionWithRole`, which logs its arguments and returns `true`, or
/// returns the value or reverts with the data set by the test. It checks no role and makes no
/// call, except for a nested motion set by the test, which it applies once on the calling factory.
contract RolesStub {
    event ExecTransactionWithRole(
        address to, uint256 value, bytes data, uint8 operation, bytes32 roleKey, bool shouldRevert
    );

    bool public returnValue = true;
    bool public reverts;
    bytes public revertData;
    uint256 public callsCount;

    bytes public nestedMotion;
    /// @dev The `policyVersion` of the calling factory, read before the nested motion is applied
    uint256 public policyVersionDuringWrite;
    string public nestedMotionRevertReason;

    function setReturnValue(bool _returnValue) external {
        returnValue = _returnValue;
    }

    function setRevertData(bytes calldata _revertData) external {
        reverts = true;
        revertData = _revertData;
    }

    function setNestedMotion(bytes calldata _evmScriptCallData) external {
        nestedMotion = _evmScriptCallData;
    }

    function execTransactionWithRole(
        address _to,
        uint256 _value,
        bytes calldata _data,
        uint8 _operation,
        bytes32 _roleKey,
        bool _shouldRevert
    ) external returns (bool) {
        if (reverts) {
            bytes memory data = revertData;
            assembly {
                revert(add(data, 32), mload(data))
            }
        }
        if (nestedMotion.length != 0) _applyNestedMotion();

        callsCount += 1;

        emit ExecTransactionWithRole(_to, _value, _data, _operation, _roleKey, _shouldRevert);

        return returnValue;
    }

    /// @dev Clears the nested motion first, so the writes of a nested motion that passes do not
    /// apply it again
    function _applyNestedMotion() private {
        bytes memory evmScriptCallData = nestedMotion;
        delete nestedMotion;

        ExecuteTreasuryRoleTransactions factory = ExecuteTreasuryRoleTransactions(msg.sender);
        policyVersionDuringWrite = factory.policyVersion();

        try factory.applyMotion(evmScriptCallData) {}
        catch Error(string memory reason) {
            nestedMotionRevertReason = reason;
        }
    }
}
