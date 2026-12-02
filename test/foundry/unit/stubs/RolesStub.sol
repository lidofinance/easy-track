// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.6;

/// @notice Stands in for a Zodiac Roles v2 modifier that `ExecuteTreasuryRoleTransactions`
/// writes through.
/// @dev Keeps only `execTransactionWithRole`: it logs its arguments and returns `true`, or the
/// value or the revert data set by the test. It makes no call and checks no role.
contract RolesStub {
    event ExecTransactionWithRole(
        address to, uint256 value, bytes data, uint8 operation, bytes32 roleKey, bool shouldRevert
    );

    bool public returnValue = true;
    bool public reverts;
    bytes public revertData;
    uint256 public callsCount;

    function setReturnValue(bool _returnValue) external {
        returnValue = _returnValue;
    }

    function setRevertData(bytes calldata _revertData) external {
        reverts = true;
        revertData = _revertData;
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

        callsCount += 1;
        emit ExecTransactionWithRole(_to, _value, _data, _operation, _roleKey, _shouldRevert);

        return returnValue;
    }
}
