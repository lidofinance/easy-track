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
///         from the bytecode vendored in `test/foundry/fixtures/`, with the executor as reporter.
contract ReportNESTRevenueLinesFreshFactoryTest is EasyTrackScenarioBase {
    string internal constant REVENUE_SOURCE_ARTIFACT =
        "test/foundry/fixtures/ReportedRevenueSource.json";

    bytes32 internal constant LINE_A = "LINE_A";
    bytes32 internal constant LINE_B = "LINE_B";

    uint256 internal constant MAX_DAILY_REVENUE_A = 10_000e18;
    uint256 internal constant MAX_DAILY_REVENUE_B = 2_000e18;

    uint256 internal constant REVENUE_A = 250_000e18;
    uint256 internal constant REVENUE_B = 15_000e18;

    IReportNESTRevenueLines internal factory;
    IReportedRevenueSource internal source;

    address internal sourceAdmin = makeAddr("revenueSourceAdmin");

    uint256 internal periodStartA;
    uint256 internal periodStartB;

    function setUp() public {
        _forkAndInitialize();

        creator = makeAddr("trustedCaller");
        periodStartA = vm.getBlockTimestamp() - 30 days;
        periodStartB = vm.getBlockTimestamp() - 10 days;

        IReportedRevenueSource.InitialRevenueLine[] memory lines =
            new IReportedRevenueSource.InitialRevenueLine[](2);
        lines[0] =
            IReportedRevenueSource.InitialRevenueLine(LINE_A, MAX_DAILY_REVENUE_A, periodStartA);
        lines[1] =
            IReportedRevenueSource.InitialRevenueLine(LINE_B, MAX_DAILY_REVENUE_B, periodStartB);
        source = IReportedRevenueSource(
            deployCode(REVENUE_SOURCE_ARTIFACT, abi.encode(sourceAdmin, lines))
        );
        vm.label(address(source), "ReportedRevenueSource");

        bytes32 reporterRole = source.REPORTER_ROLE();
        _grantRole(address(source), reporterRole, evmScriptExecutor);

        assertTrue(
            IAccessControlEnumerable(address(source)).hasRole(reporterRole, evmScriptExecutor),
            "setup: executor is reporter"
        );

        DeployReportNESTRevenueLines script = new DeployReportNESTRevenueLines();
        factory = IReportNESTRevenueLines(script.deploy(creator, address(source)));
        evmScriptFactory = address(factory);

        assertEq(factory.trustedCaller(), creator, "trustedCaller");
        assertEq(factory.REPORTED_REVENUE_SOURCE(), address(source), "REPORTED_REVENUE_SOURCE");

        _registerFactory(
            evmScriptFactory,
            abi.encodePacked(source, IReportedRevenueSource.reportRevenue.selector)
        );
    }

    function testFork_ReportsSeveralLinesByMotion() external {
        uint256 periodEnd = vm.getBlockTimestamp();
        bytes memory callData = _callData(periodEnd);

        uint256 motionId = _createMotion(callData);

        assertEq(source.getCumulativeRevenueUSD(), 0, "cumulative revenue before enactment");

        _enactMotion(motionId, callData);

        _assertLine(LINE_A, periodEnd, REVENUE_A);
        _assertLine(LINE_B, periodEnd, REVENUE_B);
        assertEq(source.getCumulativeRevenueUSD(), REVENUE_A + REVENUE_B, "cumulative revenue");
    }

    /// @dev The new ceiling restarts line A's period, so the motion's period start is stale
    function testFork_RevertWhen_MaxDailyRevenueIsSetWhileMotionIsOpen() external {
        bytes memory callData = _callData(vm.getBlockTimestamp());

        uint256 motionId = _createMotion(callData);

        uint256 restartedAt = vm.getBlockTimestamp() + 1 hours;
        vm.warp(restartedAt);
        vm.prank(sourceAdmin);
        source.setMaxDailyRevenueUSD(LINE_A, MAX_DAILY_REVENUE_A);

        _passMotionDuration();

        vm.prank(stranger);
        vm.expectRevert("PERIOD_START_MISMATCH");
        easyTrack.enactMotion(motionId, callData);

        _assertLine(LINE_A, restartedAt, 0);
        _assertLine(LINE_B, periodStartB, 0);
        assertEq(source.getCumulativeRevenueUSD(), 0, "cumulative revenue");
    }

    /// @dev The first motion's report moves the period start, so the second one is stale
    function testFork_RevertWhen_SecondMotionOnTheSameLinesIsEnacted() external {
        uint256 periodEnd = vm.getBlockTimestamp();
        bytes memory callData = _callData(periodEnd);

        uint256 firstId = _createMotion(callData);
        uint256 secondId = _createMotion(callData);

        _enactMotion(firstId, callData);

        vm.prank(stranger);
        vm.expectRevert("PERIOD_START_MISMATCH");
        easyTrack.enactMotion(secondId, callData);

        _assertLine(LINE_A, periodEnd, REVENUE_A);
        _assertLine(LINE_B, periodEnd, REVENUE_B);
        assertEq(source.getCumulativeRevenueUSD(), REVENUE_A + REVENUE_B, "cumulative revenue");
    }

    /// @dev Both lines from their start to `periodEnd`
    function _callData(uint256 periodEnd) private view returns (bytes memory) {
        IReportNESTRevenueLines.RevenueReport[] memory reports =
            new IReportNESTRevenueLines.RevenueReport[](2);
        reports[0] =
            IReportNESTRevenueLines.RevenueReport(LINE_A, periodStartA, periodEnd, REVENUE_A);
        reports[1] =
            IReportNESTRevenueLines.RevenueReport(LINE_B, periodStartB, periodEnd, REVENUE_B);

        return abi.encode(reports);
    }

    function _assertLine(bytes32 lineId, uint256 lastReportedPeriodEnd, uint256 cumulativeRevenue)
        private
        view
    {
        (bytes32 id,, uint256 periodEnd, uint256 cumulative) = source.revenueLines(lineId);

        assertEq(id, lineId, "lineId");
        assertEq(periodEnd, lastReportedPeriodEnd, "lastReportedPeriodEnd");
        assertEq(cumulative, cumulativeRevenue, "cumulativeRevenueUSD");
    }
}
