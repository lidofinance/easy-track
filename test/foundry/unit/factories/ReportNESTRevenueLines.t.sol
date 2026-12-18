// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.6;

import {Test} from "forge-std/Test.sol";
import {ReportNESTRevenueLines} from "contracts/EVMScriptFactories/ReportNESTRevenueLines.sol";
import {IReportedRevenueSource} from "contracts/interfaces/IReportedRevenueSource.sol";
import {ReportedRevenueSourceStub} from "test/foundry/unit/stubs/ReportedRevenueSourceStub.sol";
import {EVMScripts} from "test/foundry/unit/helpers/EVMScripts.sol";

contract ReportNESTRevenueLinesTest is Test {
    uint64 internal constant NOW = 1_800_000_000;

    bytes32 internal constant LINE_A = "LINE_A";
    bytes32 internal constant LINE_B = "LINE_B";
    bytes32 internal constant LINE_C = "LINE_C";
    bytes32 internal constant LINE_WITHOUT_ALLOWANCE = "LINE_WITHOUT_ALLOWANCE";
    bytes32 internal constant UNKNOWN_LINE = "UNKNOWN_LINE";

    uint64 internal constant PERIOD_START_A = NOW - 7 days;
    uint64 internal constant PERIOD_START_B = NOW - 3 days;
    uint64 internal constant PERIOD_START_C = NOW - 30 days;

    uint128 internal constant ALLOWANCE_A = 100_000e18;
    uint128 internal constant ALLOWANCE_B = 5_000e18;
    uint64 internal constant ALLOWANCE_EXPIRES_AT = NOW + 30 days;

    uint128 internal constant REVENUE_A = 42_000e18;
    uint128 internal constant REVENUE_B = 1_000e18;

    address internal trustedCaller = makeAddr("trustedCaller");
    address internal stranger = makeAddr("stranger");

    ReportedRevenueSourceStub internal source;
    ReportNESTRevenueLines internal factory;

    function setUp() public {
        vm.warp(NOW);

        source = new ReportedRevenueSourceStub();
        source.addRevenueLine(LINE_A, PERIOD_START_A);
        source.addRevenueLine(LINE_B, PERIOD_START_B);
        source.addRevenueLine(LINE_C, PERIOD_START_C);
        source.setRevenueAllowance(LINE_A, ALLOWANCE_A, ALLOWANCE_EXPIRES_AT);
        source.setRevenueAllowance(LINE_B, ALLOWANCE_B, ALLOWANCE_EXPIRES_AT);
        // Line C may book zero reports alone
        source.setRevenueAllowance(LINE_C, 0, ALLOWANCE_EXPIRES_AT);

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
            ReportNESTRevenueLines.RevenueReport(LINE_A, PERIOD_START_A, NOW - 1 days, REVENUE_A);
        reports[1] =
            ReportNESTRevenueLines.RevenueReport(LINE_A, PERIOD_START_A, NOW - 1 days, REVENUE_A);

        vm.expectRevert("LINE_IDS_NOT_SORTED");
        factory.createEVMScript(trustedCaller, abi.encode(reports));
    }

    function test_RevertWhen_LineIdsAreNotSorted() external {
        ReportNESTRevenueLines.RevenueReport[] memory reports =
            new ReportNESTRevenueLines.RevenueReport[](2);
        reports[0] = ReportNESTRevenueLines.RevenueReport(LINE_B, PERIOD_START_B, NOW, REVENUE_B);
        reports[1] =
            ReportNESTRevenueLines.RevenueReport(LINE_A, PERIOD_START_A, NOW - 1 days, REVENUE_A);

        vm.expectRevert("LINE_IDS_NOT_SORTED");
        factory.createEVMScript(trustedCaller, abi.encode(reports));
    }

    function test_RevertWhen_PeriodEndEqualsPeriodStart() external {
        ReportNESTRevenueLines.RevenueReport[] memory reports = _oneReport(
            ReportNESTRevenueLines.RevenueReport(LINE_A, PERIOD_START_A, PERIOD_START_A, 0)
        );

        vm.expectRevert("PERIOD_END_NOT_AFTER_START");
        factory.createEVMScript(trustedCaller, abi.encode(reports));
    }

    function test_RevertWhen_PeriodEndIsBeforePeriodStart() external {
        ReportNESTRevenueLines.RevenueReport[] memory reports = _oneReport(
            ReportNESTRevenueLines.RevenueReport(LINE_A, PERIOD_START_A, PERIOD_START_A - 1, 0)
        );

        vm.expectRevert("PERIOD_END_NOT_AFTER_START");
        factory.createEVMScript(trustedCaller, abi.encode(reports));
    }

    function test_RevertWhen_PeriodEndIsInFuture() external {
        ReportNESTRevenueLines.RevenueReport[] memory reports =
            _oneReport(ReportNESTRevenueLines.RevenueReport(LINE_A, PERIOD_START_A, NOW + 1, 0));

        vm.expectRevert("PERIOD_END_IN_FUTURE");
        factory.createEVMScript(trustedCaller, abi.encode(reports));
    }

    function test_RevertWhen_PeriodEndExceedsUint64() external {
        bytes memory callData =
            _encodeOneReport(LINE_A, PERIOD_START_A, uint256(type(uint64).max) + 1, 0);

        vm.expectRevert(bytes(""));
        factory.createEVMScript(trustedCaller, callData);
    }

    function test_RevertWhen_RevenueLineDoesNotExist() external {
        ReportNESTRevenueLines.RevenueReport[] memory reports =
            _oneReport(ReportNESTRevenueLines.RevenueReport(UNKNOWN_LINE, PERIOD_START_A, NOW, 0));

        vm.expectRevert("REVENUE_LINE_DOES_NOT_EXIST");
        factory.createEVMScript(trustedCaller, abi.encode(reports));
    }

    function test_RevertWhen_PeriodStartMismatches() external {
        ReportNESTRevenueLines.RevenueReport[] memory reports =
            _oneReport(ReportNESTRevenueLines.RevenueReport(LINE_A, PERIOD_START_A + 1, NOW, 0));

        vm.expectRevert("PERIOD_START_MISMATCH");
        factory.createEVMScript(trustedCaller, abi.encode(reports));
    }

    function test_RevertWhen_PeriodStartMismatchesInLaterReport() external {
        ReportNESTRevenueLines.RevenueReport[] memory reports =
            new ReportNESTRevenueLines.RevenueReport[](2);
        reports[0] =
            ReportNESTRevenueLines.RevenueReport(LINE_A, PERIOD_START_A, NOW - 1 days, REVENUE_A);
        reports[1] = ReportNESTRevenueLines.RevenueReport(LINE_B, PERIOD_START_B + 1, NOW, 0);

        vm.expectRevert("PERIOD_START_MISMATCH");
        factory.createEVMScript(trustedCaller, abi.encode(reports));
    }

    function test_RevertWhen_LineHasNoAllowance() external {
        source.addRevenueLine(LINE_WITHOUT_ALLOWANCE, PERIOD_START_A);

        ReportNESTRevenueLines.RevenueReport[] memory reports = _oneReport(
            ReportNESTRevenueLines.RevenueReport(LINE_WITHOUT_ALLOWANCE, PERIOD_START_A, NOW, 0)
        );

        vm.expectRevert("NO_ALLOWANCE");
        factory.createEVMScript(trustedCaller, abi.encode(reports));
    }

    function test_RevertWhen_AllowanceIsExpired() external {
        ReportNESTRevenueLines.RevenueReport[] memory reports = _oneReport(
            ReportNESTRevenueLines.RevenueReport(LINE_A, PERIOD_START_A, NOW - 1 days, REVENUE_A)
        );

        vm.warp(ALLOWANCE_EXPIRES_AT + 1);

        vm.expectRevert("ALLOWANCE_EXPIRED");
        factory.createEVMScript(trustedCaller, abi.encode(reports));
    }

    function test_RevertWhen_RevenueExceedsAllowance() external {
        ReportNESTRevenueLines.RevenueReport[] memory reports = _oneReport(
            ReportNESTRevenueLines.RevenueReport(LINE_A, PERIOD_START_A, NOW, ALLOWANCE_A + 1)
        );

        vm.expectRevert("REVENUE_EXCEEDS_ALLOWANCE");
        factory.createEVMScript(trustedCaller, abi.encode(reports));
    }

    function test_RevertWhen_RevenueExceedsZeroAllowance() external {
        ReportNESTRevenueLines.RevenueReport[] memory reports =
            _oneReport(ReportNESTRevenueLines.RevenueReport(LINE_C, PERIOD_START_C, NOW, 1));

        vm.expectRevert("REVENUE_EXCEEDS_ALLOWANCE");
        factory.createEVMScript(trustedCaller, abi.encode(reports));
    }

    function test_RevertWhen_RevenueExceedsUint128() external {
        bytes memory callData =
            _encodeOneReport(LINE_A, PERIOD_START_A, NOW, uint256(type(uint128).max) + 1);

        vm.expectRevert(bytes(""));
        factory.createEVMScript(trustedCaller, callData);
    }

    function test_CreatesEVMScriptForOneReport() external view {
        ReportNESTRevenueLines.RevenueReport[] memory reports = _oneReport(
            ReportNESTRevenueLines.RevenueReport(LINE_A, PERIOD_START_A, NOW - 1 days, REVENUE_A)
        );

        bytes memory evmScript = factory.createEVMScript(trustedCaller, abi.encode(reports));

        assertEq(evmScript, _encodeScript(reports[0]), "evmScript");
    }

    function test_CreatesEVMScriptForSeveralReports() external view {
        ReportNESTRevenueLines.RevenueReport[] memory reports = _severalReports();

        bytes memory evmScript = factory.createEVMScript(trustedCaller, abi.encode(reports));

        bytes[] memory calls = new bytes[](3);
        calls[0] = _encodeCall(reports[0]);
        calls[1] = _encodeCall(reports[1]);
        calls[2] = _encodeCall(reports[2]);

        assertEq(evmScript, EVMScripts.encodeCallScript(address(source), calls), "evmScript");
    }

    function test_AcceptsRevenueAtAllowance() external view {
        ReportNESTRevenueLines.RevenueReport[] memory reports = _oneReport(
            ReportNESTRevenueLines.RevenueReport(LINE_A, PERIOD_START_A, NOW, ALLOWANCE_A)
        );

        bytes memory evmScript = factory.createEVMScript(trustedCaller, abi.encode(reports));

        assertEq(evmScript, _encodeScript(reports[0]), "evmScript");
    }

    function test_AcceptsZeroRevenueUnderZeroAllowance() external view {
        ReportNESTRevenueLines.RevenueReport[] memory reports = _oneReport(
            ReportNESTRevenueLines.RevenueReport(LINE_C, PERIOD_START_C, NOW - 10 days, 0)
        );

        bytes memory evmScript = factory.createEVMScript(trustedCaller, abi.encode(reports));

        assertEq(evmScript, _encodeScript(reports[0]), "evmScript");
    }

    function test_AcceptsPeriodEndAtBlockTimestamp() external view {
        ReportNESTRevenueLines.RevenueReport[] memory reports = _oneReport(
            ReportNESTRevenueLines.RevenueReport(LINE_B, PERIOD_START_B, NOW, REVENUE_B)
        );

        bytes memory evmScript = factory.createEVMScript(trustedCaller, abi.encode(reports));

        assertEq(evmScript, _encodeScript(reports[0]), "evmScript");
    }

    function test_AcceptsReportAtAllowanceDeadline() external {
        ReportNESTRevenueLines.RevenueReport[] memory reports = _oneReport(
            ReportNESTRevenueLines.RevenueReport(LINE_A, PERIOD_START_A, NOW, REVENUE_A)
        );

        vm.warp(ALLOWANCE_EXPIRES_AT);

        bytes memory evmScript = factory.createEVMScript(trustedCaller, abi.encode(reports));

        assertEq(evmScript, _encodeScript(reports[0]), "evmScript");
    }

    // --- decodeEVMScriptCallData ---

    function test_DecodesEVMScriptCallData() external view {
        ReportNESTRevenueLines.RevenueReport[] memory reports = _severalReports();

        ReportNESTRevenueLines.RevenueReport[] memory decoded =
            factory.decodeEVMScriptCallData(abi.encode(reports));

        assertEq(decoded.length, reports.length, "length");
        for (uint256 i; i < reports.length; ++i) {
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

    /// @dev Three lines in ascending lineId order, the last one a zero report
    function _severalReports()
        private
        pure
        returns (ReportNESTRevenueLines.RevenueReport[] memory reports)
    {
        reports = new ReportNESTRevenueLines.RevenueReport[](3);
        reports[0] =
            ReportNESTRevenueLines.RevenueReport(LINE_A, PERIOD_START_A, NOW - 1 days, REVENUE_A);
        reports[1] = ReportNESTRevenueLines.RevenueReport(LINE_B, PERIOD_START_B, NOW, REVENUE_B);
        reports[2] = ReportNESTRevenueLines.RevenueReport(LINE_C, PERIOD_START_C, NOW - 10 days, 0);
    }

    function _oneReport(ReportNESTRevenueLines.RevenueReport memory report)
        private
        pure
        returns (ReportNESTRevenueLines.RevenueReport[] memory reports)
    {
        reports = new ReportNESTRevenueLines.RevenueReport[](1);
        reports[0] = report;
    }

    /// @dev A one-element RevenueReport[] laid out by hand, so a field may exceed its type
    function _encodeOneReport(
        bytes32 lineId,
        uint256 periodStart,
        uint256 periodEnd,
        uint256 revenueUSD
    ) private pure returns (bytes memory) {
        uint256 arrayOffset = 0x20;
        uint256 arrayLength = 1;

        return abi.encode(arrayOffset, arrayLength, lineId, periodStart, periodEnd, revenueUSD);
    }

    function _encodeCall(ReportNESTRevenueLines.RevenueReport memory report)
        private
        pure
        returns (bytes memory)
    {
        return abi.encodeWithSelector(
            IReportedRevenueSource.reportRevenue.selector,
            report.lineId,
            report.periodStart,
            report.periodEnd,
            report.revenueUSD
        );
    }

    function _encodeScript(ReportNESTRevenueLines.RevenueReport memory report)
        private
        view
        returns (bytes memory)
    {
        return EVMScripts.encodeCallScript(address(source), _encodeCall(report));
    }
}
