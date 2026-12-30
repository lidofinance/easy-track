// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity ^0.8.25;

import {DeployReportNESTRevenueLines} from "script/DeployReportNESTRevenueLines.s.sol";
import {EasyTrackScenarioBase} from "test/foundry/helpers/EasyTrackScenarioBase.sol";
import {
    IAccessControlEnumerable,
    IReportedRevenueSource
} from "test/foundry/interfaces/External.sol";
import {IReportNESTRevenueLines} from "test/foundry/interfaces/Factories.sol";

/// @notice A fresh `ReportNESTRevenueLines` from the `forge build` artifacts, registered in the
///         deployed Easy Track. Its target is a fresh NEST `ReportedRevenueSource`, deployed
///         from the bytecode vendored in `test/foundry/fixtures/`, with the executor as reporter
///         and an allowance granted to each line.
contract ReportNESTRevenueLinesFreshFactoryTest is EasyTrackScenarioBase {
    string internal constant REVENUE_SOURCE_ARTIFACT =
        "test/foundry/fixtures/ReportedRevenueSource.json";

    bytes32 internal constant LINE_A = "LINE_A";
    bytes32 internal constant LINE_B = "LINE_B";

    uint128 internal constant ALLOWANCE_A = 300_000e18;
    uint128 internal constant ALLOWANCE_B = 20_000e18;
    uint64 internal constant ALLOWANCE_DURATION = 30 days;

    uint128 internal constant REVENUE_A = 250_000e18;
    uint128 internal constant REVENUE_B = 15_000e18;

    IReportNESTRevenueLines internal factory;
    IReportedRevenueSource internal source;

    address internal sourceAdmin = makeAddr("revenueSourceAdmin");

    uint64 internal periodStartA;
    uint64 internal periodStartB;
    uint64 internal allowanceExpiresAt;

    function setUp() public {
        _forkAndInitialize();

        creator = makeAddr("trustedCaller");
        periodStartA = _toUint64(vm.getBlockTimestamp() - 30 days);
        periodStartB = _toUint64(vm.getBlockTimestamp() - 10 days);
        allowanceExpiresAt = _toUint64(vm.getBlockTimestamp() + ALLOWANCE_DURATION);

        IReportedRevenueSource.InitialRevenueLine[] memory lines =
            new IReportedRevenueSource.InitialRevenueLine[](2);
        lines[0] = IReportedRevenueSource.InitialRevenueLine(LINE_A, periodStartA);
        lines[1] = IReportedRevenueSource.InitialRevenueLine(LINE_B, periodStartB);
        source = IReportedRevenueSource(
            deployCode(REVENUE_SOURCE_ARTIFACT, abi.encode(sourceAdmin, lines))
        );
        vm.label(address(source), "ReportedRevenueSource");

        vm.startPrank(sourceAdmin);
        source.setRevenueAllowance(LINE_A, ALLOWANCE_A, allowanceExpiresAt);
        source.setRevenueAllowance(LINE_B, ALLOWANCE_B, allowanceExpiresAt);
        vm.stopPrank();

        _grantRole(address(source), source.REPORTER_ROLE(), evmScriptExecutor);

        DeployReportNESTRevenueLines script = new DeployReportNESTRevenueLines();
        factory = IReportNESTRevenueLines(script.deploy(creator, address(source)));
        evmScriptFactory = address(factory);

        _registerFactory(
            evmScriptFactory,
            abi.encodePacked(source, IReportedRevenueSource.reportRevenue.selector)
        );
    }

    function testFork_SetUpState() external view {
        assertTrue(
            IAccessControlEnumerable(address(source))
                .hasRole(source.REPORTER_ROLE(), evmScriptExecutor),
            "executor is reporter"
        );
        assertEq(factory.trustedCaller(), creator, "trustedCaller");
        assertEq(factory.REPORTED_REVENUE_SOURCE(), address(source), "REPORTED_REVENUE_SOURCE");
        _assertLine(LINE_A, ALLOWANCE_A, allowanceExpiresAt, periodStartA, 0);
        _assertLine(LINE_B, ALLOWANCE_B, allowanceExpiresAt, periodStartB, 0);
    }

    function testFork_ReportsSeveralLinesByMotion() external {
        uint64 periodEnd = _toUint64(vm.getBlockTimestamp());
        bytes memory callData = _callData(periodEnd);

        uint256 motionId = _createMotion(callData);

        assertEq(source.getCumulativeRevenueUSD(), 0, "cumulative revenue before enactment");

        _enactMotion(motionId, callData);

        _assertLine(LINE_A, ALLOWANCE_A - REVENUE_A, allowanceExpiresAt, periodEnd, REVENUE_A);
        _assertLine(LINE_B, ALLOWANCE_B - REVENUE_B, allowanceExpiresAt, periodEnd, REVENUE_B);
        assertEq(source.getCumulativeRevenueUSD(), REVENUE_A + REVENUE_B, "cumulative revenue");
    }

    /// @dev The cut allowance no longer covers line A's report, so the whole motion fails
    function testFork_RevertWhen_AllowanceIsCutWhileMotionIsOpen() external {
        bytes memory callData = _callData(_toUint64(vm.getBlockTimestamp()));

        uint256 motionId = _createMotion(callData);

        vm.prank(sourceAdmin);
        source.setRevenueAllowance(LINE_A, REVENUE_A - 1, allowanceExpiresAt);

        _passMotionDuration();

        vm.prank(stranger);
        vm.expectRevert("REVENUE_EXCEEDS_ALLOWANCE");
        easyTrack.enactMotion(motionId, callData);

        _assertLine(LINE_A, REVENUE_A - 1, allowanceExpiresAt, periodStartA, 0);
        _assertLine(LINE_B, ALLOWANCE_B, allowanceExpiresAt, periodStartB, 0);
        assertEq(source.getCumulativeRevenueUSD(), 0, "cumulative revenue");
    }

    /// @dev Line A's new deadline passes before the motion duration does
    function testFork_RevertWhen_AllowanceExpiresWhileMotionIsOpen() external {
        bytes memory callData = _callData(_toUint64(vm.getBlockTimestamp()));

        uint256 motionId = _createMotion(callData);

        uint64 expiresAt = _toUint64(vm.getBlockTimestamp() + 1 hours);

        vm.prank(sourceAdmin);
        source.setRevenueAllowance(LINE_A, ALLOWANCE_A, expiresAt);

        _passMotionDuration();

        vm.prank(stranger);
        vm.expectRevert("ALLOWANCE_EXPIRED");
        easyTrack.enactMotion(motionId, callData);

        _assertLine(LINE_A, ALLOWANCE_A, expiresAt, periodStartA, 0);
        _assertLine(LINE_B, ALLOWANCE_B, allowanceExpiresAt, periodStartB, 0);
        assertEq(source.getCumulativeRevenueUSD(), 0, "cumulative revenue");
    }

    /// @dev The first motion's report moves the period start, so the second one is stale
    function testFork_RevertWhen_SecondMotionOnTheSameLinesIsEnacted() external {
        uint64 periodEnd = _toUint64(vm.getBlockTimestamp());
        bytes memory callData = _callData(periodEnd);

        uint256 firstId = _createMotion(callData);
        uint256 secondId = _createMotion(callData);

        _enactMotion(firstId, callData);

        vm.prank(stranger);
        vm.expectRevert("PERIOD_START_MISMATCH");
        easyTrack.enactMotion(secondId, callData);

        _assertLine(LINE_A, ALLOWANCE_A - REVENUE_A, allowanceExpiresAt, periodEnd, REVENUE_A);
        _assertLine(LINE_B, ALLOWANCE_B - REVENUE_B, allowanceExpiresAt, periodEnd, REVENUE_B);
        assertEq(source.getCumulativeRevenueUSD(), REVENUE_A + REVENUE_B, "cumulative revenue");
    }

    /// @dev Both lines from their start to `periodEnd`
    function _callData(uint64 periodEnd) private view returns (bytes memory) {
        IReportNESTRevenueLines.RevenueReport[] memory reports =
            new IReportNESTRevenueLines.RevenueReport[](2);
        reports[0] =
            IReportNESTRevenueLines.RevenueReport(LINE_A, periodStartA, periodEnd, REVENUE_A);
        reports[1] =
            IReportNESTRevenueLines.RevenueReport(LINE_B, periodStartB, periodEnd, REVENUE_B);

        return abi.encode(reports);
    }

    function _assertLine(
        bytes32 lineId,
        uint128 allowanceUSD,
        uint64 allowanceExpiresAt_,
        uint64 lastReportedPeriodEnd,
        uint128 cumulativeRevenueUSD
    ) private view {
        (bytes32 id, uint128 allowance, uint64 expiresAt, uint64 periodEnd, uint128 cumulative) =
            source.revenueLines(lineId);

        assertEq(id, lineId, "lineId");
        assertEq(allowance, allowanceUSD, "allowanceUSD");
        assertEq(expiresAt, allowanceExpiresAt_, "allowanceExpiresAt");
        assertEq(periodEnd, lastReportedPeriodEnd, "lastReportedPeriodEnd");
        assertEq(cumulative, cumulativeRevenueUSD, "cumulativeRevenueUSD");
    }
}
