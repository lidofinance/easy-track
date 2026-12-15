// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity ^0.8.25;

import {LidoLendScenarioBase} from "test/foundry/helpers/LidoLendScenarioBase.sol";
import {IERC20} from "test/foundry/interfaces/External.sol";
import {
    IAdaptiveCurveIrm,
    ICircuitBreaker,
    IIrmRouter,
    ILidoLendERC4626,
    ILidoLendMarketFactory,
    ILidoLendOwner,
    ILidoLendPreseeder,
    IRiskStewardDashboard,
    MarketParams
} from "test/foundry/interfaces/LidoLend.sol";

/// @notice A fresh `LidoLendActivateMarket` from the `forge build` artifacts over the live
///         protocol and the live `LidoLendPreseeder`, registered in the deployed Easy Track, whose
///         executor holds every role the activation script calls with. The market it activates is
///         a fresh inert one: the live market factory deploys its controller and vault for the
///         `weth-wsteth` tokens and oracle at another LLTV, sharing the live market's guardian
///         registry and configuration, and the preseeder is funded with the preseed's WETH.
contract LidoLendActivateMarketFreshFactoryTest is LidoLendScenarioBase {
    struct ActivationParams {
        MarketParams marketParams;
        address irmConfig;
        address controller;
        bool enableSettlement;
        address steward;
        address pauserCommittee;
        address preseedVault;
        uint256 fee;
    }

    /// @dev The inert market's LLTV, another than the live market's
    uint256 internal constant INERT_LLTV = 0.945e18;
    uint256 internal constant FEE = 0.1e18;
    uint256 internal constant MIN_DEAD_DEPOSIT_SHARES = 1e9;

    MarketParams internal inertParams;
    bytes32 internal inertMarketId;
    address internal inertController;
    address internal inertVault;
    address internal irmConfig;
    uint256 internal preseedAssets;

    address internal steward = makeAddr("steward");
    address internal pauserCommittee = makeAddr("pauserCommittee");

    function setUp() public override {
        super.setUp();

        _deployInertMarket();

        irmConfig = adaptiveCurveIrm.marketCurveConfig(MARKET_ID);

        (uint256 marketSupplyAssets, uint256 vaultAssets) = preseeder.previewPreseed(inertVault);
        preseedAssets = marketSupplyAssets + vaultAssets;
        address weth = inertParams.loanToken;
        deal(weth, address(preseeder), IERC20(weth).balanceOf(address(preseeder)) + preseedAssets);

        _deployAndRegisterFactory(
            "LidoLendActivateMarket",
            abi.encode(
                creator,
                lidoLendOwner,
                irmRouter,
                adaptiveCurveIrm,
                marketFactory,
                circuitBreaker,
                dashboard,
                preseeder
            ),
            abi.encodePacked(
                abi.encodePacked(
                    adaptiveCurveIrm,
                    IAdaptiveCurveIrm.applyIrmConfig.selector,
                    irmRouter,
                    IIrmRouter.setMarketIrm.selector,
                    lidoLendOwner,
                    ILidoLendOwner.createMarket.selector,
                    dashboard,
                    IRiskStewardDashboard.addMarketSteward.selector
                ),
                abi.encodePacked(
                    circuitBreaker,
                    ICircuitBreaker.registerPauser.selector,
                    preseeder,
                    ILidoLendPreseeder.preseedMarket.selector,
                    lidoLendOwner,
                    ILidoLendOwner.setFee.selector
                )
            )
        );
    }

    function testFork_ActivatesMarketWithSettlementAndFee() external {
        _activate(true, FEE);
    }

    /// @dev Without a fee the script has no `setFee` call
    function testFork_ActivatesMarketWithoutSettlementOrFee() external {
        _activate(false, 0);
    }

    /// @dev The preseeder's recoverer takes its WETH back while the motion waits: the factory's
    ///      re-check at enactment rejects a preseed it could not pay for
    function testFork_RevertWhen_PreseederDrainedBeforeEnactment() external {
        bytes memory callData = _callData(true, FEE);
        uint256 motionId = _createMotion(callData);

        address weth = inertParams.loanToken;
        uint256 balance = IERC20(weth).balanceOf(address(preseeder));

        vm.prank(preseedRecoverer);
        preseeder.recoverERC20(weth, preseedRecoverer, balance);

        assertEq(IERC20(weth).balanceOf(address(preseeder)), 0, "setup: preseeder drained");

        _expectEnactRevert(motionId, callData, "INSUFFICIENT_ASSET_BALANCE");

        assertEq(core.market(inertMarketId).lastUpdate, 0, "market after the attempt");
    }

    /// @dev The live market cannot be activated again
    function testFork_RevertWhen_MarketAlreadyCreated() external {
        bytes memory callData = abi.encode(
            ActivationParams({
                marketParams: marketParams,
                irmConfig: irmConfig,
                controller: address(controller),
                enableSettlement: true,
                steward: steward,
                pauserCommittee: pauserCommittee,
                preseedVault: MARKET_VAULT,
                fee: FEE
            })
        );

        vm.prank(creator);
        vm.expectRevert("MARKET_ALREADY_CREATED");
        easyTrack.createMotion(evmScriptFactory, callData);
    }

    function _activate(bool enableSettlement, uint256 fee) private {
        address weth = inertParams.loanToken;
        uint256 preseederBalanceBefore = IERC20(weth).balanceOf(address(preseeder));
        address recipient = preseeder.PRESEED_RECIPIENT();
        bytes memory callData = _callData(enableSettlement, fee);

        uint256 motionsBefore = easyTrack.getMotions().length;
        uint256 motionId = _createMotion(callData);

        assertEq(easyTrack.getMotions().length, motionsBefore + 1, "motions after creation");
        assertEq(core.market(inertMarketId).lastUpdate, 0, "market before enactment");

        _enactMotion(motionId, callData);

        assertEq(easyTrack.getMotions().length, motionsBefore, "motions after enactment");

        // Created on the core with its controller, settlement choice and fee
        assertNotEq(core.market(inertMarketId).lastUpdate, 0, "market after enactment");
        assertEq(core.marketController(inertMarketId), inertController, "controller");
        assertEq(core.isSettlementEnabled(inertMarketId), enableSettlement, "settlement");
        assertEq(core.market(inertMarketId).fee, fee, "fee");

        // Its IRM routed to the curve, with the config applied
        assertEq(irmRouter.marketIrm(inertMarketId), address(adaptiveCurveIrm), "market IRM");
        assertEq(adaptiveCurveIrm.marketCurveConfig(inertMarketId), irmConfig, "IRM config");

        // Its steward appointed and its pauser registered
        assertTrue(dashboard.isMarketSteward(inertMarketId, steward), "steward");
        assertEq(circuitBreaker.getPauser(inertController), pauserCommittee, "pauser");

        // Preseeded: the dead shares locked in the market and the vault, paid by the preseeder
        (uint256 supplyShares,,) = core.position(inertMarketId, recipient);
        assertEq(supplyShares, MIN_DEAD_DEPOSIT_SHARES, "market dead shares");
        assertGe(
            ILidoLendERC4626(inertVault).balanceOf(recipient),
            MIN_DEAD_DEPOSIT_SHARES,
            "vault dead shares"
        );
        assertEq(
            IERC20(weth).balanceOf(address(preseeder)),
            preseederBalanceBefore - preseedAssets,
            "preseeder balance"
        );

        // The same activation cannot be proposed again
        vm.prank(creator);
        vm.expectRevert("MARKET_ALREADY_CREATED");
        easyTrack.createMotion(evmScriptFactory, callData);
    }

    /// @dev The controller and vault of a market the core has not created, by the live market
    ///      factory, as a market deployment does
    function _deployInertMarket() private {
        require(marketParams.lltv != INERT_LLTV, "the inert LLTV is the live market's");

        ILidoLendMarketFactory.MarketSpec memory spec = ILidoLendMarketFactory.MarketSpec({
            loanToken: marketParams.loanToken,
            collateralToken: marketParams.collateralToken,
            oracle: marketParams.oracle,
            lltv: INERT_LLTV,
            guardianSignals: address(guardianSignals),
            supplyCap: controller.supplyCap(),
            activationConfig: controller.collateralActivationConfig(),
            settlementConfig: controller.settlementConfig()
        });

        (inertMarketId, inertController, inertVault) = marketFactory.deployMarketComponents(
            spec, ILidoLendMarketFactory.ERC4626WrapperSpec("Scenario WETH (wstETH)", "scWETH")
        );

        inertParams = marketParams;
        inertParams.lltv = INERT_LLTV;

        vm.label(inertController, "inert controller");
        vm.label(inertVault, "inert vault");

        assertEq(keccak256(abi.encode(inertParams)), inertMarketId, "setup: inert market id");
        assertEq(core.market(inertMarketId).lastUpdate, 0, "setup: market not created");
        assertEq(ILidoLendERC4626(inertVault).totalSupply(), 0, "setup: vault empty");
    }

    function _callData(bool enableSettlement, uint256 fee) private view returns (bytes memory) {
        return abi.encode(
            ActivationParams({
                marketParams: inertParams,
                irmConfig: irmConfig,
                controller: inertController,
                enableSettlement: enableSettlement,
                steward: steward,
                pauserCommittee: pauserCommittee,
                preseedVault: inertVault,
                fee: fee
            })
        );
    }
}
