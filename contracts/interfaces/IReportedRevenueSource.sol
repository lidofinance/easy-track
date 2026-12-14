// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.6;

/// @notice Minimal subset of NEST `ReportedRevenueSource` used by Easy Track factories.
interface IReportedRevenueSource {
    function reportRevenue(
        bytes32 lineId,
        uint256 periodStart,
        uint256 periodEnd,
        uint256 revenueUSD
    ) external;

    function revenueLines(bytes32 lineId)
        external
        view
        returns (
            bytes32,
            uint256 maxDailyRevenueUSD,
            uint256 lastReportedPeriodEnd,
            uint256 cumulativeRevenueUSD
        );
}
