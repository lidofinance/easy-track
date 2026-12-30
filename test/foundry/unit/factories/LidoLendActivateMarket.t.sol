// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.6;

import {Test} from "forge-std/Test.sol";
import {
    LidoLendActivateMarket
} from "contracts/EVMScriptFactories/lidoLendFactories/LidoLendActivateMarket.sol";
import {
    LidoLendPreseeder
} from "contracts/EVMScriptFactories/lidoLendFactories/LidoLendPreseeder.sol";
import {ILidoLend, ILidoLendERC4626, MarketParams} from "contracts/interfaces/ILidoLend.sol";
import {AdaptiveCurveIrmStub} from "contracts/test/AdaptiveCurveIrmStub.sol";
import {CircuitBreakerStub} from "contracts/test/CircuitBreakerStub.sol";
import {EVMScriptPermissionsWrapper} from "contracts/test/EVMScriptPermissionsWrapper.sol";
import {IrmRouterStub} from "contracts/test/IrmRouterStub.sol";
import {LidoLendCoreStub} from "contracts/test/LidoLendCoreStub.sol";
import {LidoLendMarketControllerStub} from "contracts/test/LidoLendMarketControllerStub.sol";
import {LidoLendMarketFactoryStub} from "contracts/test/LidoLendMarketFactoryStub.sol";
import {LidoLendOwnerStub} from "contracts/test/LidoLendOwnerStub.sol";
import {LidoLendVaultStub} from "contracts/test/LidoLendVaultStub.sol";
import {MockERC20} from "contracts/test/MockERC20.sol";
import {RiskStewardDashboardStub} from "contracts/test/RiskStewardDashboardStub.sol";
import {EVMScripts} from "test/foundry/unit/helpers/EVMScripts.sol";

contract LidoLendActivateMarketTest is Test {
    uint256 internal constant WAD = 1e18;
    uint256 internal constant LLTV = 0.8e18;
    uint256 internal constant INITIAL_FEE = 0.1e18;
    uint256 internal constant MAX_FEE = 0.25e18;
    uint256 internal constant PRESEEDER_BALANCE = 1e12;
    address internal constant COLLATERAL_TOKEN = address(uint160(2));
    address internal constant ORACLE = address(uint160(3));
    address internal constant IRM_CONFIG = address(uint160(5));
    address internal constant GUARDIAN_SIGNALS = address(uint160(10));

    address internal owner = makeAddr("owner");
    address internal stranger = makeAddr("stranger");
    address internal steward = makeAddr("steward");
    address internal pauserCommittee = makeAddr("pauserCommittee");

    LidoLendCoreStub internal coreStub;
    LidoLendOwnerStub internal ownerFacade;
    IrmRouterStub internal irmRouterStub;
    AdaptiveCurveIrmStub internal adaptiveCurveIrmStub;
    CircuitBreakerStub internal circuitBreakerStub;
    RiskStewardDashboardStub internal riskStewardDashboardStub;
    LidoLendMarketFactoryStub internal marketFactoryStub;
    LidoLendMarketControllerStub internal controllerStub;
    LidoLendVaultStub internal vaultStub;
    MockERC20 internal loanToken;
    LidoLendPreseeder internal preseeder;
    LidoLendActivateMarket internal factory;

    MarketParams internal marketParams;

    function setUp() public {
        coreStub = new LidoLendCoreStub();
        ownerFacade = new LidoLendOwnerStub();
        ownerFacade.setCore(address(coreStub));
        irmRouterStub = new IrmRouterStub();
        adaptiveCurveIrmStub = new AdaptiveCurveIrmStub();
        circuitBreakerStub = new CircuitBreakerStub(owner);
        riskStewardDashboardStub = new RiskStewardDashboardStub();
        marketFactoryStub = new LidoLendMarketFactoryStub();
        controllerStub = new LidoLendMarketControllerStub();
        controllerStub.setLidoLend(address(coreStub));
        controllerStub.setGuardianSignals(GUARDIAN_SIGNALS);
        loanToken = new MockERC20(18);
        vaultStub = new LidoLendVaultStub();
        vaultStub.setAsset(address(loanToken));
        vaultStub.setLidoLend(address(coreStub));

        // createEVMScript checks the preseeder balance through validatePreseed
        preseeder = new LidoLendPreseeder(ILidoLend(address(coreStub)), owner, owner);
        loanToken.mint(address(preseeder), PRESEEDER_BALANCE);

        marketParams = MarketParams(
            address(loanToken), COLLATERAL_TOKEN, ORACLE, address(irmRouterStub), LLTV
        );
        _bindMarket(marketParams);

        factory = new LidoLendActivateMarket(
            owner,
            address(ownerFacade),
            address(irmRouterStub),
            address(adaptiveCurveIrmStub),
            address(marketFactoryStub),
            address(circuitBreakerStub),
            address(riskStewardDashboardStub),
            address(preseeder)
        );

        vm.label(address(coreStub), "coreStub");
        vm.label(address(ownerFacade), "ownerFacade");
        vm.label(address(irmRouterStub), "irmRouterStub");
        vm.label(address(adaptiveCurveIrmStub), "adaptiveCurveIrmStub");
        vm.label(address(circuitBreakerStub), "circuitBreakerStub");
        vm.label(address(riskStewardDashboardStub), "riskStewardDashboardStub");
        vm.label(address(marketFactoryStub), "marketFactoryStub");
        vm.label(address(controllerStub), "controllerStub");
        vm.label(address(vaultStub), "vaultStub");
        vm.label(address(loanToken), "loanToken");
        vm.label(address(preseeder), "preseeder");
        vm.label(address(factory), "lidoLendActivateMarket");
    }

    function test_SetsInitialState() external view {
        assertEq(factory.trustedCaller(), owner, "trustedCaller");
        assertEq(factory.lidoLendOwner(), address(ownerFacade), "lidoLendOwner");
        assertEq(factory.lidoLend(), address(coreStub), "lidoLend");
        assertEq(factory.irmRouter(), address(irmRouterStub), "irmRouter");
        assertEq(factory.configurableIrm(), address(adaptiveCurveIrmStub), "configurableIrm");
        assertEq(
            factory.lidoLendMarketFactory(), address(marketFactoryStub), "lidoLendMarketFactory"
        );
        assertEq(factory.circuitBreaker(), address(circuitBreakerStub), "circuitBreaker");
        assertEq(
            factory.riskStewardDashboard(),
            address(riskStewardDashboardStub),
            "riskStewardDashboard"
        );
        assertEq(factory.lidoLendPreseeder(), address(preseeder), "lidoLendPreseeder");
    }

    function test_RevertWhen_TrustedCallerIsZero() external {
        vm.expectRevert("TRUSTED_CALLER_IS_ZERO_ADDRESS");
        _deployFactory(address(0), address(ownerFacade));
    }

    function test_RevertWhen_LidoLendOwnerHasNoCode() external {
        // the constructor reads LIDO_LEND() from the facade
        vm.expectRevert(bytes(""));
        _deployFactory(owner, address(0));
    }

    function test_RevertWhen_CreateEVMScriptCalledByStranger() external {
        vm.expectRevert("CALLER_IS_FORBIDDEN");
        factory.createEVMScript(stranger, abi.encode(_params()));
    }

    function test_CreatesEVMScript() external view {
        // setFee is appended last exactly when the initial fee is nonzero
        uint256[3] memory fees = [uint256(0), INITIAL_FEE, MAX_FEE];
        bool[2] memory enableSettlementValues = [false, true];
        for (uint256 i; i < fees.length; ++i) {
            for (uint256 j; j < enableSettlementValues.length; ++j) {
                LidoLendActivateMarket.ActivationParams memory params = _params();
                params.fee = fees[i];
                params.enableSettlement = enableSettlementValues[j];

                bytes memory evmScript = factory.createEVMScript(owner, abi.encode(params));

                assertEq(evmScript, _activationScript(params), "evmScript");
            }
        }
    }

    function test_AcceptsLltvJustBelowWad() external {
        MarketParams memory boundaryParams = marketParams;
        boundaryParams.lltv = WAD - 1;
        _bindMarket(boundaryParams);
        LidoLendActivateMarket.ActivationParams memory params = _params();
        params.marketParams = boundaryParams;

        bytes memory evmScript = factory.createEVMScript(owner, abi.encode(params));

        assertEq(evmScript, _activationScript(params), "evmScript");
    }

    function test_ActivationPermissionsAcceptBothScriptShapes() external {
        EVMScriptPermissionsWrapper permissions = new EVMScriptPermissionsWrapper();
        bytes memory permission = bytes.concat(
            EVMScripts.createPermission(
                address(adaptiveCurveIrmStub), AdaptiveCurveIrmStub.applyIrmConfig.selector
            ),
            EVMScripts.createPermission(
                address(irmRouterStub), IrmRouterStub.setMarketIrm.selector
            ),
            EVMScripts.createPermission(
                    address(ownerFacade), LidoLendOwnerStub.createMarket.selector
                ),
            EVMScripts.createPermission(
                address(riskStewardDashboardStub),
                RiskStewardDashboardStub.addMarketSteward.selector
            ),
            EVMScripts.createPermission(
                address(circuitBreakerStub), CircuitBreakerStub.registerPauser.selector
            ),
            EVMScripts.createPermission(
                address(preseeder), LidoLendPreseeder.preseedMarket.selector
            ),
            EVMScripts.createPermission(address(ownerFacade), LidoLendOwnerStub.setFee.selector)
        );

        uint256[2] memory fees = [uint256(0), INITIAL_FEE];
        for (uint256 i; i < fees.length; ++i) {
            LidoLendActivateMarket.ActivationParams memory params = _params();
            params.fee = fees[i];

            bytes memory evmScript = factory.createEVMScript(owner, abi.encode(params));

            assertTrue(permissions.canExecuteEVMScript(permission, evmScript), "canExecute");
        }
    }

    function test_RevertWhen_LoanTokenIsZero() external {
        LidoLendActivateMarket.ActivationParams memory params = _params();
        params.marketParams.loanToken = address(0);
        _expectCreateRevert(params, "ZERO_LOAN_TOKEN");
    }

    function test_RevertWhen_CollateralTokenIsZero() external {
        LidoLendActivateMarket.ActivationParams memory params = _params();
        params.marketParams.collateralToken = address(0);
        _expectCreateRevert(params, "ZERO_COLLATERAL_TOKEN");
    }

    function test_RevertWhen_OracleIsZero() external {
        LidoLendActivateMarket.ActivationParams memory params = _params();
        params.marketParams.oracle = address(0);
        _expectCreateRevert(params, "ZERO_ORACLE");
    }

    function test_RevertWhen_IrmConfigIsZero() external {
        LidoLendActivateMarket.ActivationParams memory params = _params();
        params.irmConfig = address(0);
        _expectCreateRevert(params, "ZERO_IRM_CONFIG");
    }

    function test_RevertWhen_ControllerIsZero() external {
        LidoLendActivateMarket.ActivationParams memory params = _params();
        params.controller = address(0);
        _expectCreateRevert(params, "ZERO_CONTROLLER");
    }

    function test_RevertWhen_StewardIsZero() external {
        LidoLendActivateMarket.ActivationParams memory params = _params();
        params.steward = address(0);
        _expectCreateRevert(params, "ZERO_STEWARD");
    }

    function test_RevertWhen_PauserCommitteeIsZero() external {
        LidoLendActivateMarket.ActivationParams memory params = _params();
        params.pauserCommittee = address(0);
        _expectCreateRevert(params, "ZERO_PAUSER_COMMITTEE");
    }

    function test_RevertWhen_LltvIsWad() external {
        LidoLendActivateMarket.ActivationParams memory params = _params();
        params.marketParams.lltv = WAD;
        _expectCreateRevert(params, "MAX_LLTV_EXCEEDED");
    }

    function test_RevertWhen_FeeIsTooHigh() external {
        LidoLendActivateMarket.ActivationParams memory params = _params();
        params.fee = MAX_FEE + 1;
        _expectCreateRevert(params, "MAX_FEE_EXCEEDED");
    }

    function test_RevertWhen_IrmIsNotRouter() external {
        LidoLendActivateMarket.ActivationParams memory params = _params();
        params.marketParams.irm = address(uint160(123));
        _expectCreateRevert(params, "IRM_NOT_ROUTER");
    }

    function test_RevertWhen_MarketIsAlreadyCreated() external {
        _activateMarket();
        _expectCreateRevert(_params(), "MARKET_ALREADY_CREATED");
    }

    function test_RevertWhen_MarketIsCreatedAfterCreation() external {
        bytes memory callData = abi.encode(_params());
        factory.createEVMScript(owner, callData);

        _activateMarket();

        vm.expectRevert("MARKET_ALREADY_CREATED");
        factory.createEVMScript(owner, callData);
    }

    // preseeder checks, run through LidoLendPreseeder.validatePreseed

    function test_RevertWhen_PreseedVaultIsZero() external {
        LidoLendActivateMarket.ActivationParams memory params = _params();
        params.preseedVault = ILidoLendERC4626(address(0));
        _expectCreateRevert(params, "ZERO_VAULT");
    }

    function test_RevertWhen_PreseedVaultCoreMismatches() external {
        vaultStub.setLidoLend(address(new LidoLendCoreStub()));
        _expectCreateRevert(_params(), "LIDO_LEND_MISMATCH");
    }

    function test_RevertWhen_PreseedVaultMarketMismatches() external {
        vaultStub.setMarketId(keccak256("other"));
        _expectCreateRevert(_params(), "MARKET_ID_MISMATCH");
    }

    function test_RevertWhen_PreseedVaultAssetMismatches() external {
        vaultStub.setAsset(address(new MockERC20(18)));
        _expectCreateRevert(_params(), "VAULT_ASSET_MISMATCH");
    }

    function test_RevertWhen_PreseedVaultIsNotEmpty() external {
        loanToken.mint(address(this), 1);
        loanToken.approve(address(vaultStub), 1);
        vaultStub.mint(1, address(this));

        _expectCreateRevert(_params(), "VAULT_NOT_EMPTY");
    }

    function test_RevertWhen_PreseedExceedsVaultMaxDeposit() external {
        vaultStub.setMaxDeposit(0);
        _expectCreateRevert(_params(), "PRESEED_EXCEEDS_MAX_DEPOSIT");
    }

    function test_RevertWhen_PreseederIsDrainedAfterCreation() external {
        bytes memory callData = abi.encode(_params());
        factory.createEVMScript(owner, callData);

        vm.prank(owner);
        preseeder.recoverERC20(address(loanToken), owner, PRESEEDER_BALANCE);

        vm.expectRevert("INSUFFICIENT_ASSET_BALANCE");
        factory.createEVMScript(owner, callData);
    }

    // market factory checks

    function test_RevertWhen_MarketFactoryRejectsController() external {
        marketFactoryStub.setRejectControllerValidation(true);
        _expectCreateRevert(_params(), "INVALID_CONTROLLER_VALIDATION");
    }

    function test_RevertWhen_MarketFactoryRejectsWrapper() external {
        marketFactoryStub.setRejectWrapperValidation(true);
        _expectCreateRevert(_params(), "INVALID_WRAPPER_VALIDATION");
    }

    function test_RevertWhen_ControllerIsNotExpected() external {
        LidoLendMarketControllerStub otherController = new LidoLendMarketControllerStub();
        otherController.setGuardianSignals(GUARDIAN_SIGNALS);
        LidoLendActivateMarket.ActivationParams memory params = _params();
        params.controller = address(otherController);

        _expectCreateRevert(params, "INVALID_CONTROLLER_VALIDATION");
    }

    function test_RevertWhen_ControllerHasNoCode() external {
        // guardianSignals() is read from the controller before the market factory validates it
        LidoLendActivateMarket.ActivationParams memory params = _params();
        params.controller = makeAddr("eoaController");

        vm.expectRevert(bytes(""));
        factory.createEVMScript(owner, abi.encode(params));
    }

    // calldata

    function test_RevertWhen_CallDataIsMalformed() external {
        vm.expectRevert(bytes(""));
        factory.createEVMScript(owner, hex"000000");
    }

    function test_DecodesEVMScriptCallData() external view {
        LidoLendActivateMarket.ActivationParams memory params = _params();
        params.enableSettlement = true;

        LidoLendActivateMarket.ActivationParams memory decoded =
            factory.decodeEVMScriptCallData(abi.encode(params));

        assertEq(abi.encode(decoded.marketParams), abi.encode(marketParams), "marketParams");
        assertEq(decoded.irmConfig, IRM_CONFIG, "irmConfig");
        assertEq(decoded.controller, address(controllerStub), "controller");
        assertTrue(decoded.enableSettlement, "enableSettlement");
        assertEq(decoded.steward, steward, "steward");
        assertEq(decoded.pauserCommittee, pauserCommittee, "pauserCommittee");
        assertEq(address(decoded.preseedVault), address(vaultStub), "preseedVault");
        assertEq(decoded.fee, INITIAL_FEE, "fee");
    }

    function test_RevertWhen_DecodingMalformedCallData() external {
        vm.expectRevert(bytes(""));
        factory.decodeEVMScriptCallData(hex"000000");
    }

    /// @dev Points the controller, the vault and the market factory expectations at `params`
    function _bindMarket(MarketParams memory params) private {
        bytes32 marketId = keccak256(abi.encode(params));
        controllerStub.setMarketId(marketId);
        vaultStub.setMarketId(marketId);
        marketFactoryStub.setExpectedValidation(
            address(controllerStub), marketId, GUARDIAN_SIGNALS, address(vaultStub), params
        );
    }

    function _activateMarket() private {
        coreStub.activateMarket(
            keccak256(abi.encode(marketParams)),
            LidoLendCoreStub.MarketParams(
                marketParams.loanToken,
                marketParams.collateralToken,
                marketParams.oracle,
                marketParams.irm,
                marketParams.lltv
            ),
            false
        );
    }

    function _deployFactory(address trustedCaller, address lidoLendOwner) private {
        new LidoLendActivateMarket(
            trustedCaller,
            lidoLendOwner,
            address(irmRouterStub),
            address(adaptiveCurveIrmStub),
            address(marketFactoryStub),
            address(circuitBreakerStub),
            address(riskStewardDashboardStub),
            address(preseeder)
        );
    }

    function _params() private view returns (LidoLendActivateMarket.ActivationParams memory) {
        return LidoLendActivateMarket.ActivationParams({
            marketParams: marketParams,
            irmConfig: IRM_CONFIG,
            controller: address(controllerStub),
            enableSettlement: false,
            steward: steward,
            pauserCommittee: pauserCommittee,
            preseedVault: ILidoLendERC4626(address(vaultStub)),
            fee: INITIAL_FEE
        });
    }

    function _expectCreateRevert(
        LidoLendActivateMarket.ActivationParams memory params,
        string memory reason
    ) private {
        vm.expectRevert(bytes(reason));
        factory.createEVMScript(owner, abi.encode(params));
    }

    function _activationScript(LidoLendActivateMarket.ActivationParams memory params)
        private
        view
        returns (bytes memory)
    {
        uint256 callsCount = params.fee == 0 ? 6 : 7;
        address[] memory targets = new address[](callsCount);
        bytes[] memory datas = new bytes[](callsCount);

        targets[0] = address(adaptiveCurveIrmStub);
        datas[0] = abi.encodeWithSelector(
            AdaptiveCurveIrmStub.applyIrmConfig.selector, params.marketParams, params.irmConfig
        );
        targets[1] = address(irmRouterStub);
        datas[1] = abi.encodeWithSelector(
            IrmRouterStub.setMarketIrm.selector, params.marketParams, address(adaptiveCurveIrmStub)
        );
        targets[2] = address(ownerFacade);
        datas[2] = abi.encodeWithSelector(
            LidoLendOwnerStub.createMarket.selector,
            params.marketParams,
            params.controller,
            params.enableSettlement
        );
        targets[3] = address(riskStewardDashboardStub);
        datas[3] = abi.encodeWithSelector(
            RiskStewardDashboardStub.addMarketSteward.selector,
            keccak256(abi.encode(params.marketParams)),
            params.steward
        );
        targets[4] = address(circuitBreakerStub);
        datas[4] = abi.encodeWithSelector(
            CircuitBreakerStub.registerPauser.selector, params.controller, params.pauserCommittee
        );
        targets[5] = address(preseeder);
        datas[5] = abi.encodeWithSelector(
            LidoLendPreseeder.preseedMarket.selector, params.marketParams, params.preseedVault
        );
        if (params.fee != 0) {
            targets[6] = address(ownerFacade);
            datas[6] = abi.encodeWithSelector(
                LidoLendOwnerStub.setFee.selector, params.marketParams, params.fee
            );
        }

        return EVMScripts.encodeCallScript(targets, datas);
    }
}
