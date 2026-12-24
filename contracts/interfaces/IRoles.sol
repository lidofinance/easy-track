// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.6;

/// @notice Minimal subset of the Zodiac Roles v2 modifier
interface IRoles {
    /// @notice Executes a transaction through the modifier under a role
    /// @param to Address to call
    /// @param value Ether to send with the call
    /// @param data Call data
    /// @param operation 0 for a call, 1 for a delegatecall
    /// @param roleKey Key of the role the caller acts under
    /// @param shouldRevert Whether to revert when the transaction fails
    /// @return success Whether the transaction succeeded
    function execTransactionWithRole(
        address to,
        uint256 value,
        bytes calldata data,
        uint8 operation,
        bytes32 roleKey,
        bool shouldRevert
    ) external returns (bool success);
}
