// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.6;

/// @notice Stands in for the Easy Track contract that `ExecuteTreasuryRoleTransactions` reads its
/// executor from
/// @dev Keeps only the `evmScriptExecutor` getter and its setter, which anyone may call
contract EasyTrackStub {
    address public evmScriptExecutor;

    function setEVMScriptExecutor(address _evmScriptExecutor) external {
        evmScriptExecutor = _evmScriptExecutor;
    }
}
