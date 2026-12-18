// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.6;

/// @notice Minimal subset of NEST `ReportedRevenueSource` used by Easy Track factories.
interface IReportedRevenueSource {
    function reportRevenue(
        bytes32 _lineId,
        uint64 _periodStart,
        uint64 _periodEnd,
        uint128 _revenueUSD
    ) external;

    function revenueLines(bytes32 _lineId)
        external
        view
        returns (
            bytes32 lineId,
            uint128 allowanceUSD,
            uint64 allowanceExpiresAt,
            uint64 lastReportedPeriodEnd,
            uint128 cumulativeRevenueUSD
        );
}
