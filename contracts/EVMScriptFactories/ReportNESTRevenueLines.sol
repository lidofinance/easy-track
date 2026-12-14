// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.6;

import {TrustedCaller} from "../TrustedCaller.sol";
import {EVMScriptCreator} from "../libraries/EVMScriptCreator.sol";
import {IEVMScriptFactory} from "../interfaces/IEVMScriptFactory.sol";
import {IReportedRevenueSource} from "../interfaces/IReportedRevenueSource.sol";

/// @notice Creates EVMScript to report revenue lines' USD revenue to the NEST ReportedRevenueSource
contract ReportNESTRevenueLines is TrustedCaller, IEVMScriptFactory {
    // -------------
    // STRUCTS
    // -------------

    struct RevenueReport {
        bytes32 lineId;
        uint256 periodStart;
        uint256 periodEnd;
        uint256 revenueUSD;
    }

    // -------------
    // ERRORS
    // -------------

    string private constant ERROR_ZERO_REPORTED_REVENUE_SOURCE_ADDRESS =
        "ZERO_REPORTED_REVENUE_SOURCE_ADDRESS";
    string private constant ERROR_EMPTY_REPORTS = "EMPTY_REPORTS";
    string private constant ERROR_LINE_IDS_NOT_SORTED = "LINE_IDS_NOT_SORTED";
    string private constant ERROR_REVENUE_LINE_DOES_NOT_EXIST = "REVENUE_LINE_DOES_NOT_EXIST";
    string private constant ERROR_PERIOD_START_MISMATCH = "PERIOD_START_MISMATCH";
    string private constant ERROR_PERIOD_END_NOT_AFTER_START = "PERIOD_END_NOT_AFTER_START";
    string private constant ERROR_PERIOD_END_IN_FUTURE = "PERIOD_END_IN_FUTURE";
    string private constant ERROR_REVENUE_EXCEEDS_LIMIT = "REVENUE_EXCEEDS_LIMIT";

    // -------------
    // IMMUTABLES
    // -------------

    /// @notice Address of the NEST ReportedRevenueSource contract
    IReportedRevenueSource public immutable REPORTED_REVENUE_SOURCE;

    // -------------
    // CONSTRUCTOR
    // -------------

    /// @notice Creates ReportNESTRevenueLines factory
    /// @param _trustedCaller Address of trusted caller (e.g. reporting committee multisig)
    /// @param _reportedRevenueSource Address of the NEST ReportedRevenueSource contract
    constructor(address _trustedCaller, address _reportedRevenueSource)
        TrustedCaller(_trustedCaller)
    {
        require(_reportedRevenueSource != address(0), ERROR_ZERO_REPORTED_REVENUE_SOURCE_ADDRESS);
        REPORTED_REVENUE_SOURCE = IReportedRevenueSource(_reportedRevenueSource);
    }

    // -------------
    // EXTERNAL METHODS
    // -------------

    /// @notice Creates EVMScript to report revenue of one or more revenue lines
    /// @param _creator Address who creates EVMScript
    /// @param _evmScriptCallData Encoded RevenueReport[] where each item is
    ///    (bytes32 lineId, uint256 periodStart, uint256 periodEnd, uint256 revenueUSD),
    ///    revenueUSD 1e18-scaled, items in strictly ascending lineId order
    function createEVMScript(address _creator, bytes calldata _evmScriptCallData)
        external
        view
        override
        onlyTrustedCaller(_creator)
        returns (bytes memory)
    {
        RevenueReport[] memory reports = _decodeEVMScriptCallData(_evmScriptCallData);
        _validateReports(reports);

        bytes[] memory reportsCallData = new bytes[](reports.length);
        for (uint256 i = 0; i < reports.length; ++i) {
            reportsCallData[i] = abi.encode(
                reports[i].lineId,
                reports[i].periodStart,
                reports[i].periodEnd,
                reports[i].revenueUSD
            );
        }

        return EVMScriptCreator.createEVMScript(
            address(REPORTED_REVENUE_SOURCE),
            REPORTED_REVENUE_SOURCE.reportRevenue.selector,
            reportsCallData
        );
    }

    /// @notice Decodes call data used by createEVMScript method
    /// @param _evmScriptCallData Encoded RevenueReport[]
    /// @return Revenue reports, one per revenue line
    function decodeEVMScriptCallData(bytes calldata _evmScriptCallData)
        external
        pure
        returns (RevenueReport[] memory)
    {
        return _decodeEVMScriptCallData(_evmScriptCallData);
    }

    // ------------------
    // PRIVATE METHODS
    // ------------------

    function _decodeEVMScriptCallData(bytes calldata _evmScriptCallData)
        private
        pure
        returns (RevenueReport[] memory)
    {
        return abi.decode(_evmScriptCallData, (RevenueReport[]));
    }

    function _validateReports(RevenueReport[] memory _reports) private view {
        require(_reports.length > 0, ERROR_EMPTY_REPORTS);

        for (uint256 i = 0; i < _reports.length; ++i) {
            RevenueReport memory report = _reports[i];

            require(i == 0 || report.lineId > _reports[i - 1].lineId, ERROR_LINE_IDS_NOT_SORTED);

            // forge-lint: disable-start(unused-return)
            (, uint256 maxDailyRevenueUSD, uint256 lastReportedPeriodEnd,) =
                REPORTED_REVENUE_SOURCE.revenueLines(report.lineId);
            // forge-lint: disable-end(unused-return)
            require(lastReportedPeriodEnd != 0, ERROR_REVENUE_LINE_DOES_NOT_EXIST);
            require(report.periodStart == lastReportedPeriodEnd, ERROR_PERIOD_START_MISMATCH);
            require(report.periodEnd > report.periodStart, ERROR_PERIOD_END_NOT_AFTER_START);
            // forge-lint: disable-next-line(block-timestamp)
            require(report.periodEnd <= block.timestamp, ERROR_PERIOD_END_IN_FUTURE);
            require(
                report.revenueUSD
                    <= (maxDailyRevenueUSD * (report.periodEnd - report.periodStart)) / 1 days,
                ERROR_REVENUE_EXCEEDS_LIMIT
            );
        }
    }
}
