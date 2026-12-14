// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.6;

/// @notice Stands in for the NEST `ReportedRevenueSource` that `ReportNESTRevenueLines` reads.
/// @dev Keeps only the `revenueLines` getter, with lines the test adds. It books no report.
contract ReportedRevenueSourceStub {
    struct RevenueLine {
        bytes32 lineId;
        uint256 maxDailyRevenueUSD;
        uint256 lastReportedPeriodEnd;
        uint256 cumulativeRevenueUSD;
    }

    mapping(bytes32 => RevenueLine) public revenueLines;

    function addRevenueLine(bytes32 _lineId, uint256 _maxDailyRevenueUSD, uint256 _periodStart)
        external
    {
        revenueLines[_lineId] = RevenueLine(_lineId, _maxDailyRevenueUSD, _periodStart, 0);
    }
}
