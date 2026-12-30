// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.6;

/// @notice Stands in for the NEST `ReportedRevenueSource` that `ReportNESTRevenueLines` reads.
/// @dev Keeps only the `revenueLines` getter, with the lines and allowances the test sets. It
///      books no report.
contract ReportedRevenueSourceStub {
    struct RevenueLine {
        bytes32 lineId;
        uint128 allowanceUSD;
        uint64 allowanceExpiresAt;
        uint64 lastReportedPeriodEnd;
        uint128 cumulativeRevenueUSD;
    }

    mapping(bytes32 => RevenueLine) public revenueLines;

    function addRevenueLine(bytes32 _lineId, uint64 _initialPeriodStart) external {
        RevenueLine storage line = revenueLines[_lineId];
        line.lineId = _lineId;
        line.lastReportedPeriodEnd = _initialPeriodStart;
    }

    function setRevenueAllowance(bytes32 _lineId, uint128 _allowanceUSD, uint64 _allowanceExpiresAt)
        external
    {
        RevenueLine storage line = revenueLines[_lineId];
        line.allowanceUSD = _allowanceUSD;
        line.allowanceExpiresAt = _allowanceExpiresAt;
    }
}
