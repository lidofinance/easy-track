// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.6;

import {Test} from "forge-std/Test.sol";
import {ReportNESTRevenueLines} from "contracts/EVMScriptFactories/ReportNESTRevenueLines.sol";
import {IReportedRevenueSource} from "contracts/interfaces/IReportedRevenueSource.sol";
import {ReportedRevenueSourceStub} from "test/foundry/unit/stubs/ReportedRevenueSourceStub.sol";
import {EVMScripts} from "test/foundry/unit/helpers/EVMScripts.sol";

contract ReportNESTRevenueLinesTest is Test {
    uint256 internal constant NOW = 1_800_000_000;

    bytes32 internal constant LINE_A = "LINE_A";
    bytes32 internal constant LINE_B = "LINE_B";
    bytes32 internal constant LINE_C = "LINE_C";
    bytes32 internal constant UNKNOWN_LINE = "UNKNOWN_LINE";

    uint256 internal constant MAX_DAILY_REVENUE_A = 10_000e18;
    uint256 internal constant MAX_DAILY_REVENUE_B = 5_000e18;
    uint256 internal constant MAX_DAILY_REVENUE_C = 1_000e18;

    uint256 internal constant PERIOD_START_A = NOW - 7 days;
    uint256 internal constant PERIOD_START_B = NOW - 3 days;
    uint256 internal constant PERIOD_START_C = NOW - 30 days;

    uint256 internal constant LIMIT_A_FOR_6_5_DAYS = MAX_DAILY_REVENUE_A * 13 / 2;

    address internal trustedCaller = makeAddr("trustedCaller");
    address internal stranger = makeAddr("stranger");

    ReportedRevenueSourceStub internal source;
    ReportNESTRevenueLines internal factory;

    function setUp() public {
        vm.warp(NOW);

        source = new ReportedRevenueSourceStub();
        source.addRevenueLine(LINE_A, MAX_DAILY_REVENUE_A, PERIOD_START_A);
        source.addRevenueLine(LINE_B, MAX_DAILY_REVENUE_B, PERIOD_START_B);
        source.addRevenueLine(LINE_C, MAX_DAILY_REVENUE_C, PERIOD_START_C);

        factory = new ReportNESTRevenueLines(trustedCaller, address(source));

        vm.label(address(source), "reportedRevenueSource");
        vm.label(address(factory), "reportNESTRevenueLines");
    }

    // --- constructor ---

    function test_SetsInitialState() external view {
        assertEq(factory.trustedCaller(), trustedCaller, "trustedCaller");
        assertEq(
            address(factory.REPORTED_REVENUE_SOURCE()), address(source), "REPORTED_REVENUE_SOURCE"
        );
    }

    function test_RevertWhen_TrustedCallerIsZero() external {
        vm.expectRevert("TRUSTED_CALLER_IS_ZERO_ADDRESS");
        new ReportNESTRevenueLines(address(0), address(source));
    }

    function test_RevertWhen_ReportedRevenueSourceIsZero() external {
        vm.expectRevert("ZERO_REPORTED_REVENUE_SOURCE_ADDRESS");
        new ReportNESTRevenueLines(trustedCaller, address(0));
    }

    // --- createEVMScript ---

    function test_CreatesEVMScriptForOneReport() external view {
        ReportNESTRevenueLines.RevenueReport[] memory reports =
            new ReportNESTRevenueLines.RevenueReport[](1);
        reports[0] =
            ReportNESTRevenueLines.RevenueReport(LINE_A, PERIOD_START_A, NOW - 1 days, 42_000e18);

        bytes memory evmScript = factory.createEVMScript(trustedCaller, abi.encode(reports));

        assertEq(
            evmScript,
            EVMScripts.encodeCallScript(
                address(source),
                abi.encodeWithSelector(
                    IReportedRevenueSource.reportRevenue.selector,
                    LINE_A,
                    PERIOD_START_A,
                    NOW - 1 days,
                    42_000e18
                )
            ),
            "evmScript"
        );
    }

    function test_CreatesEVMScriptForSeveralReports() external view {
        ReportNESTRevenueLines.RevenueReport[] memory reports = _severalReports();

        bytes memory evmScript = factory.createEVMScript(trustedCaller, abi.encode(reports));

        bytes[] memory calls = new bytes[](3);
        calls[0] = abi.encodeWithSelector(
            IReportedRevenueSource.reportRevenue.selector,
            LINE_A,
            PERIOD_START_A,
            NOW - 1 days,
            42_000e18
        );
        calls[1] = abi.encodeWithSelector(
            IReportedRevenueSource.reportRevenue.selector, LINE_B, PERIOD_START_B, NOW, 1_000e18
        );
        calls[2] = abi.encodeWithSelector(
            IReportedRevenueSource.reportRevenue.selector, LINE_C, PERIOD_START_C, NOW - 10 days, 0
        );

        assertEq(evmScript, EVMScripts.encodeCallScript(address(source), calls), "evmScript");
    }

    function test_AcceptsRevenueAtLimit() external view {
        ReportNESTRevenueLines.RevenueReport[] memory reports =
            new ReportNESTRevenueLines.RevenueReport[](1);
        reports[0] = ReportNESTRevenueLines.RevenueReport(
            LINE_A, PERIOD_START_A, NOW - 12 hours, LIMIT_A_FOR_6_5_DAYS
        );

        bytes memory evmScript = factory.createEVMScript(trustedCaller, abi.encode(reports));

        assertEq(evmScript, _scriptOf(reports[0]), "evmScript");
    }

    function test_AcceptsPeriodEndAtBlockTimestamp() external view {
        ReportNESTRevenueLines.RevenueReport[] memory reports =
            new ReportNESTRevenueLines.RevenueReport[](1);
        reports[0] =
            ReportNESTRevenueLines.RevenueReport(LINE_B, PERIOD_START_B, block.timestamp, 1e18);

        bytes memory evmScript = factory.createEVMScript(trustedCaller, abi.encode(reports));

        assertEq(evmScript, _scriptOf(reports[0]), "evmScript");
    }

    function test_AcceptsZeroRevenue() external view {
        ReportNESTRevenueLines.RevenueReport[] memory reports =
            new ReportNESTRevenueLines.RevenueReport[](1);
        reports[0] = ReportNESTRevenueLines.RevenueReport(LINE_C, PERIOD_START_C, NOW - 10 days, 0);

        bytes memory evmScript = factory.createEVMScript(trustedCaller, abi.encode(reports));

        assertEq(evmScript, _scriptOf(reports[0]), "evmScript");
    }

    function test_RevertWhen_CreatorIsNotTrusted() external {
        vm.expectRevert("CALLER_IS_FORBIDDEN");
        factory.createEVMScript(stranger, abi.encode(_severalReports()));
    }

    function test_RevertWhen_ReportsAreEmpty() external {
        vm.expectRevert("EMPTY_REPORTS");
        factory.createEVMScript(
            trustedCaller, abi.encode(new ReportNESTRevenueLines.RevenueReport[](0))
        );
    }

    function test_RevertWhen_LineIdIsDuplicated() external {
        ReportNESTRevenueLines.RevenueReport[] memory reports =
            new ReportNESTRevenueLines.RevenueReport[](2);
        reports[0] =
            ReportNESTRevenueLines.RevenueReport(LINE_A, PERIOD_START_A, NOW - 1 days, 1e18);
        reports[1] =
            ReportNESTRevenueLines.RevenueReport(LINE_A, PERIOD_START_A, NOW - 1 days, 1e18);

        vm.expectRevert("LINE_IDS_NOT_SORTED");
        factory.createEVMScript(trustedCaller, abi.encode(reports));
    }

    function test_RevertWhen_LineIdsAreNotSorted() external {
        ReportNESTRevenueLines.RevenueReport[] memory reports =
            new ReportNESTRevenueLines.RevenueReport[](2);
        reports[0] = ReportNESTRevenueLines.RevenueReport(LINE_B, PERIOD_START_B, NOW, 1e18);
        reports[1] =
            ReportNESTRevenueLines.RevenueReport(LINE_A, PERIOD_START_A, NOW - 1 days, 1e18);

        vm.expectRevert("LINE_IDS_NOT_SORTED");
        factory.createEVMScript(trustedCaller, abi.encode(reports));
    }

    function test_RevertWhen_RevenueLineDoesNotExist() external {
        ReportNESTRevenueLines.RevenueReport[] memory reports =
            new ReportNESTRevenueLines.RevenueReport[](1);
        reports[0] = ReportNESTRevenueLines.RevenueReport(UNKNOWN_LINE, PERIOD_START_A, NOW, 0);

        vm.expectRevert("REVENUE_LINE_DOES_NOT_EXIST");
        factory.createEVMScript(trustedCaller, abi.encode(reports));
    }

    function test_RevertWhen_PeriodStartMismatches() external {
        ReportNESTRevenueLines.RevenueReport[] memory reports =
            new ReportNESTRevenueLines.RevenueReport[](1);
        reports[0] = ReportNESTRevenueLines.RevenueReport(LINE_A, PERIOD_START_A + 1, NOW, 0);

        vm.expectRevert("PERIOD_START_MISMATCH");
        factory.createEVMScript(trustedCaller, abi.encode(reports));
    }

    function test_RevertWhen_PeriodStartMismatchesInLaterReport() external {
        ReportNESTRevenueLines.RevenueReport[] memory reports =
            new ReportNESTRevenueLines.RevenueReport[](2);
        reports[0] =
            ReportNESTRevenueLines.RevenueReport(LINE_A, PERIOD_START_A, NOW - 1 days, 1e18);
        reports[1] = ReportNESTRevenueLines.RevenueReport(LINE_B, PERIOD_START_B + 1, NOW, 0);

        vm.expectRevert("PERIOD_START_MISMATCH");
        factory.createEVMScript(trustedCaller, abi.encode(reports));
    }

    function test_RevertWhen_PeriodEndIsNotAfterStart() external {
        ReportNESTRevenueLines.RevenueReport[] memory reports =
            new ReportNESTRevenueLines.RevenueReport[](1);
        reports[0] = ReportNESTRevenueLines.RevenueReport(LINE_A, PERIOD_START_A, PERIOD_START_A, 0);

        vm.expectRevert("PERIOD_END_NOT_AFTER_START");
        factory.createEVMScript(trustedCaller, abi.encode(reports));
    }

    function test_RevertWhen_PeriodEndIsInFuture() external {
        ReportNESTRevenueLines.RevenueReport[] memory reports =
            new ReportNESTRevenueLines.RevenueReport[](1);
        reports[0] =
            ReportNESTRevenueLines.RevenueReport(LINE_A, PERIOD_START_A, block.timestamp + 1, 0);

        vm.expectRevert("PERIOD_END_IN_FUTURE");
        factory.createEVMScript(trustedCaller, abi.encode(reports));
    }

    function test_RevertWhen_RevenueExceedsLimit() external {
        ReportNESTRevenueLines.RevenueReport[] memory reports =
            new ReportNESTRevenueLines.RevenueReport[](1);
        reports[0] = ReportNESTRevenueLines.RevenueReport(
            LINE_A, PERIOD_START_A, NOW - 12 hours, LIMIT_A_FOR_6_5_DAYS + 1
        );

        vm.expectRevert("REVENUE_EXCEEDS_LIMIT");
        factory.createEVMScript(trustedCaller, abi.encode(reports));
    }

    // --- decodeEVMScriptCallData ---

    function test_DecodesEVMScriptCallData() external view {
        ReportNESTRevenueLines.RevenueReport[] memory reports = _severalReports();

        ReportNESTRevenueLines.RevenueReport[] memory decoded =
            factory.decodeEVMScriptCallData(abi.encode(reports));

        assertEq(decoded.length, reports.length, "length");
        for (uint256 i = 0; i < reports.length; ++i) {
            assertEq(decoded[i].lineId, reports[i].lineId, "lineId");
            assertEq(decoded[i].periodStart, reports[i].periodStart, "periodStart");
            assertEq(decoded[i].periodEnd, reports[i].periodEnd, "periodEnd");
            assertEq(decoded[i].revenueUSD, reports[i].revenueUSD, "revenueUSD");
        }
    }

    function test_RevertWhen_CallDataIsMalformed() external {
        vm.expectRevert(bytes(""));
        factory.decodeEVMScriptCallData(hex"00");
    }

    /// @dev Three lines in ascending lineId order, one of them a zero report
    function _severalReports()
        private
        pure
        returns (ReportNESTRevenueLines.RevenueReport[] memory reports)
    {
        reports = new ReportNESTRevenueLines.RevenueReport[](3);
        reports[0] =
            ReportNESTRevenueLines.RevenueReport(LINE_A, PERIOD_START_A, NOW - 1 days, 42_000e18);
        reports[1] = ReportNESTRevenueLines.RevenueReport(LINE_B, PERIOD_START_B, NOW, 1_000e18);
        reports[2] = ReportNESTRevenueLines.RevenueReport(LINE_C, PERIOD_START_C, NOW - 10 days, 0);
    }

    function _scriptOf(ReportNESTRevenueLines.RevenueReport memory report)
        private
        view
        returns (bytes memory)
    {
        return EVMScripts.encodeCallScript(
            address(source),
            abi.encodeWithSelector(
                IReportedRevenueSource.reportRevenue.selector,
                report.lineId,
                report.periodStart,
                report.periodEnd,
                report.revenueUSD
            )
        );
    }
}
