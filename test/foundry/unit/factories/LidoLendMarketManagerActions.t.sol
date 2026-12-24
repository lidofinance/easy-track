// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.6;

import {Test} from "forge-std/Test.sol";
import {
    LidoLendMarketManagerActions
} from "contracts/EVMScriptFactories/lidoLendFactories/LidoLendMarketManagerActions.sol";
import {MarketParams, ILidoLendMarketController} from "contracts/interfaces/ILidoLend.sol";
import {LidoLendCoreStub} from "contracts/test/LidoLendCoreStub.sol";
import {LidoLendMarketControllerStub} from "contracts/test/LidoLendMarketControllerStub.sol";
import {LidoLendOwnerStub} from "contracts/test/LidoLendOwnerStub.sol";
import {EVMScripts} from "test/foundry/unit/helpers/EVMScripts.sol";

contract LidoLendMarketManagerActionsTest is Test {
    bytes32 internal constant MARKET_ID = bytes32(uint256(1));
    bytes32 internal constant SECOND_MARKET_ID = bytes32(uint256(2));
    bytes32 internal constant UNKNOWN_MARKET_ID = bytes32(uint256(3));
    address internal constant CALLER = address(0xa1);
    uint40 internal constant MAX_DELAY_DURATION = 7 days;
    uint16 internal constant BPS = 10_000;
    uint256 internal constant MAX_FEE = 0.25e18;
    uint256 internal constant NEW_FEE = 0.1e18;
    uint256 internal constant NEW_CAP = 1_000_000 ether;

    address internal owner = makeAddr("owner");
    address internal stranger = makeAddr("stranger");

    LidoLendMarketControllerStub internal controllerStub;
    LidoLendMarketControllerStub internal secondControllerStub;
    LidoLendCoreStub internal coreStub;
    LidoLendOwnerStub internal ownerFacade;
    LidoLendMarketManagerActions internal factory;

    MarketParams internal feeMarketParams;
    bytes32 internal feeMarketId;

    function setUp() public {
        controllerStub = new LidoLendMarketControllerStub();
        secondControllerStub = new LidoLendMarketControllerStub();

        coreStub = new LidoLendCoreStub();
        coreStub.setMarketController(MARKET_ID, address(controllerStub));
        coreStub.setMarketController(SECOND_MARKET_ID, address(secondControllerStub));

        ownerFacade = new LidoLendOwnerStub();
        ownerFacade.setCore(address(coreStub));
        coreStub.setOwner(address(ownerFacade));

        // SetFee resolves the market through the core's market state, not the controller
        feeMarketParams = MarketParams(owner, stranger, owner, stranger, 0.8e18);
        feeMarketId = keccak256(abi.encode(feeMarketParams));
        coreStub.activateMarket(
            feeMarketId,
            LidoLendCoreStub.MarketParams(
                feeMarketParams.loanToken,
                feeMarketParams.collateralToken,
                feeMarketParams.oracle,
                feeMarketParams.irm,
                feeMarketParams.lltv
            ),
            false
        );

        factory = new LidoLendMarketManagerActions(owner, address(ownerFacade));

        vm.label(address(controllerStub), "controllerStub");
        vm.label(address(secondControllerStub), "secondControllerStub");
        vm.label(address(coreStub), "coreStub");
        vm.label(address(ownerFacade), "ownerFacade");
        vm.label(address(factory), "lidoLendMarketManagerActions");
    }

    function test_SetsInitialState() external view {
        assertEq(factory.trustedCaller(), owner, "trustedCaller");
        assertEq(factory.lidoLendOwner(), address(ownerFacade), "lidoLendOwner");
        assertEq(factory.lidoLend(), address(coreStub), "lidoLend");
    }

    function test_RevertWhen_TrustedCallerIsZero() external {
        vm.expectRevert("TRUSTED_CALLER_IS_ZERO_ADDRESS");
        new LidoLendMarketManagerActions(address(0), address(ownerFacade));
    }

    function test_RevertWhen_LidoLendOwnerHasNoCode() external {
        // the constructor reads LIDO_LEND() from the facade
        vm.expectRevert(bytes(""));
        new LidoLendMarketManagerActions(owner, address(0));
    }

    function test_RevertWhen_CreateEVMScriptCalledByStranger() external {
        vm.expectRevert("CALLER_IS_FORBIDDEN");
        factory.createEVMScript(stranger, _instantActivationCallData(MARKET_ID, CALLER, true));
    }

    // SetInstantActivation

    function test_CreatesSetInstantActivationEVMScript() external {
        bool[2] memory enabledValues = [true, false];
        for (uint256 i; i < enabledValues.length; ++i) {
            bool enabled = enabledValues[i];
            controllerStub.setInstantActivation(CALLER, !enabled);

            bytes memory evmScript = factory.createEVMScript(
                owner, _instantActivationCallData(MARKET_ID, CALLER, enabled)
            );

            assertEq(
                evmScript,
                _script(
                    abi.encodeWithSelector(
                        LidoLendOwnerStub.setInstantActivation.selector, MARKET_ID, CALLER, enabled
                    )
                ),
                "evmScript"
            );
        }
    }

    function test_RevertWhen_InstantActivationCallerIsZero() external {
        vm.expectRevert("ZERO_CALLER");
        factory.createEVMScript(owner, _instantActivationCallData(MARKET_ID, address(0), true));
    }

    function test_RevertWhen_InstantActivationMarketIsNotFound() external {
        vm.expectRevert("MARKET_NOT_FOUND");
        factory.createEVMScript(owner, _instantActivationCallData(UNKNOWN_MARKET_ID, CALLER, true));
    }

    function test_RevertWhen_InstantActivationStatusIsSame() external {
        bool[2] memory enabledValues = [true, false];
        for (uint256 i; i < enabledValues.length; ++i) {
            bool enabled = enabledValues[i];
            controllerStub.setInstantActivation(CALLER, enabled);

            vm.expectRevert("SAME_INSTANT_ACTIVATION_STATUS");
            factory.createEVMScript(owner, _instantActivationCallData(MARKET_ID, CALLER, enabled));
        }
    }

    function test_RevertWhen_InstantActivationIsChangedAfterCreation() external {
        bytes memory callData = _instantActivationCallData(MARKET_ID, CALLER, true);
        factory.createEVMScript(owner, callData);

        controllerStub.setInstantActivation(CALLER, true);

        vm.expectRevert("SAME_INSTANT_ACTIVATION_STATUS");
        factory.createEVMScript(owner, callData);
    }

    // SetCollateralActivationConfig

    function test_CreatesSetCollateralActivationConfigEVMScript() external view {
        ILidoLendMarketController.CollateralActivationConfig[2] memory configs =
            [_activationConfig(), _boundaryActivationConfig()];
        for (uint256 i; i < configs.length; ++i) {
            bytes memory evmScript =
                factory.createEVMScript(owner, _activationConfigCallData(MARKET_ID, configs[i]));

            assertEq(
                evmScript,
                _script(
                    abi.encodeWithSelector(
                        LidoLendOwnerStub.setMarketCollateralActivationConfig.selector,
                        MARKET_ID,
                        configs[i]
                    )
                ),
                "evmScript"
            );
        }
    }

    function test_AcceptsMaxGuardiansQuorumDelayJustAboveMaxActivationDelay() external view {
        ILidoLendMarketController.CollateralActivationConfig memory config = _activationConfig();
        config.maxGuardiansQuorumDelay = config.maxActivationDelay + 1;

        bytes memory evmScript =
            factory.createEVMScript(owner, _activationConfigCallData(MARKET_ID, config));

        assertEq(
            evmScript,
            _script(
                abi.encodeWithSelector(
                    LidoLendOwnerStub.setMarketCollateralActivationConfig.selector,
                    MARKET_ID,
                    config
                )
            ),
            "evmScript"
        );
    }

    function test_RevertWhen_CollateralActivationConfigMarketIsNotFound() external {
        vm.expectRevert("MARKET_NOT_FOUND");
        factory.createEVMScript(
            owner, _activationConfigCallData(UNKNOWN_MARKET_ID, _activationConfig())
        );
    }

    function test_RevertWhen_CollateralActivationConfigIsSame() external {
        _setControllerActivationConfig(_activationConfig());

        vm.expectRevert("SAME_CONFIG");
        factory.createEVMScript(owner, _activationConfigCallData(MARKET_ID, _activationConfig()));
    }

    function test_RevertWhen_MinActivationDelayIsZero() external {
        ILidoLendMarketController.CollateralActivationConfig memory config = _activationConfig();
        config.minActivationDelay = 0;
        _expectActivationConfigRevert(config, "ZERO_MIN_ACTIVATION_DELAY");
    }

    function test_RevertWhen_MinActivationDelayExceedsMax() external {
        ILidoLendMarketController.CollateralActivationConfig memory config = _activationConfig();
        config.minActivationDelay = config.maxActivationDelay + 1;
        _expectActivationConfigRevert(config, "INVALID_ACTIVATION_DELAYS");
    }

    function test_RevertWhen_MaxActivationDelayIsTooHigh() external {
        ILidoLendMarketController.CollateralActivationConfig memory config = _activationConfig();
        config.maxActivationDelay = MAX_DELAY_DURATION + 1;
        config.maxGuardiansQuorumDelay = 0;
        _expectActivationConfigRevert(config, "MAX_ACTIVATION_DELAY_EXCEEDED");
    }

    function test_RevertWhen_ActivatingLockDurationIsTooHigh() external {
        ILidoLendMarketController.CollateralActivationConfig memory config = _activationConfig();
        config.activatingLockDuration = MAX_DELAY_DURATION + 1;
        _expectActivationConfigRevert(config, "MAX_ACTIVATING_LOCK_DURATION_EXCEEDED");
    }

    function test_RevertWhen_MaxGuardiansQuorumDelayIsBelowMaxActivationDelay() external {
        ILidoLendMarketController.CollateralActivationConfig memory config = _activationConfig();
        config.maxGuardiansQuorumDelay = config.maxActivationDelay - 1;
        _expectActivationConfigRevert(config, "INVALID_MAX_GUARDIANS_QUORUM_DELAY");
    }

    function test_RevertWhen_MaxGuardiansQuorumDelayEqualsMaxActivationDelay() external {
        ILidoLendMarketController.CollateralActivationConfig memory config = _activationConfig();
        config.maxGuardiansQuorumDelay = config.maxActivationDelay;
        _expectActivationConfigRevert(config, "INVALID_MAX_GUARDIANS_QUORUM_DELAY");
    }

    function test_RevertWhen_MaxGuardiansQuorumDelayIsTooHigh() external {
        // above the cap and still above maxActivationDelay, so only the cap check catches it
        ILidoLendMarketController.CollateralActivationConfig memory config = _activationConfig();
        config.maxGuardiansQuorumDelay = MAX_DELAY_DURATION + 1;
        _expectActivationConfigRevert(config, "MAX_GUARDIANS_QUORUM_DELAY_EXCEEDED");
    }

    function test_RevertWhen_MinActivationAmountIsZero() external {
        ILidoLendMarketController.CollateralActivationConfig memory config = _activationConfig();
        config.minActivationAmount = 0;
        config.minDepositAmount = 0;
        _expectActivationConfigRevert(config, "ZERO_MIN_ACTIVATION_AMOUNT");
    }

    function test_RevertWhen_MaxDelayInflowIsZero() external {
        ILidoLendMarketController.CollateralActivationConfig memory config = _activationConfig();
        config.maxDelayInflow = 0;
        _expectActivationConfigRevert(config, "ZERO_MAX_DELAY_INFLOW");
    }

    function test_RevertWhen_MinDepositAmountExceedsMinActivationAmount() external {
        ILidoLendMarketController.CollateralActivationConfig memory config = _activationConfig();
        config.minDepositAmount = config.minActivationAmount + 1;
        _expectActivationConfigRevert(config, "INVALID_MIN_DEPOSIT_AMOUNT");
    }

    function test_RevertWhen_DelayPerStrikeIsTooHigh() external {
        ILidoLendMarketController.CollateralActivationConfig memory config = _activationConfig();
        config.delayPerStrike = MAX_DELAY_DURATION + 1;
        _expectActivationConfigRevert(config, "MAX_DELAY_PER_STRIKE_EXCEEDED");
    }

    function test_RevertWhen_DelayPerSuspectIsTooHigh() external {
        ILidoLendMarketController.CollateralActivationConfig memory config = _activationConfig();
        config.delayPerSuspect = MAX_DELAY_DURATION + 1;
        _expectActivationConfigRevert(config, "MAX_DELAY_PER_SUSPECT_EXCEEDED");
    }

    function test_RevertWhen_CollateralActivationConfigIsSetAfterCreation() external {
        bytes memory callData = _activationConfigCallData(MARKET_ID, _activationConfig());
        factory.createEVMScript(owner, callData);

        _setControllerActivationConfig(_activationConfig());

        vm.expectRevert("SAME_CONFIG");
        factory.createEVMScript(owner, callData);
    }

    // SetSettlementConfig

    function test_CreatesSetSettlementConfigEVMScript() external view {
        ILidoLendMarketController.SettlementConfig[2] memory configs = [
            ILidoLendMarketController.SettlementConfig(100, 200, 300, 400),
            ILidoLendMarketController.SettlementConfig(BPS, 200, 300, BPS)
        ];
        for (uint256 i; i < configs.length; ++i) {
            bytes memory evmScript =
                factory.createEVMScript(owner, _settlementConfigCallData(MARKET_ID, configs[i]));

            assertEq(
                evmScript,
                _script(
                    abi.encodeWithSelector(
                        LidoLendOwnerStub.setMarketSettlementConfig.selector, MARKET_ID, configs[i]
                    )
                ),
                "evmScript"
            );
        }
    }

    function test_RevertWhen_SettlementConfigMarketIsNotFound() external {
        vm.expectRevert("MARKET_NOT_FOUND");
        factory.createEVMScript(
            owner,
            _settlementConfigCallData(
                UNKNOWN_MARKET_ID, ILidoLendMarketController.SettlementConfig(100, 200, 300, 400)
            )
        );
    }

    function test_RevertWhen_SettlementConfigIsSame() external {
        controllerStub.setSettlementConfig(
            LidoLendMarketControllerStub.SettlementConfig(100, 200, 300, 400)
        );

        vm.expectRevert("SAME_CONFIG");
        factory.createEVMScript(
            owner,
            _settlementConfigCallData(
                MARKET_ID, ILidoLendMarketController.SettlementConfig(100, 200, 300, 400)
            )
        );
    }

    function test_RevertWhen_SliceFloorBpsIsOutOfRange() external {
        vm.expectRevert("SETTLEMENT_CONFIG_OUT_OF_RANGE");
        factory.createEVMScript(
            owner,
            _settlementConfigCallData(
                MARKET_ID, ILidoLendMarketController.SettlementConfig(BPS + 1, 200, 300, 400)
            )
        );
    }

    function test_RevertWhen_LtvStepBpsIsOutOfRange() external {
        vm.expectRevert("SETTLEMENT_CONFIG_OUT_OF_RANGE");
        factory.createEVMScript(
            owner,
            _settlementConfigCallData(
                MARKET_ID, ILidoLendMarketController.SettlementConfig(100, 200, 300, BPS + 1)
            )
        );
    }

    // SetSupplyCap

    function test_CreatesSetSupplyCapEVMScript() external {
        // zero, lower, equal and higher than the current cap are all accepted
        controllerStub.setSupplyCap(500);

        uint256[4] memory caps = [uint256(0), 400, 500, 501];
        for (uint256 i; i < caps.length; ++i) {
            bytes memory evmScript =
                factory.createEVMScript(owner, _supplyCapCallData(MARKET_ID, caps[i]));

            assertEq(
                evmScript,
                _script(
                    abi.encodeWithSelector(
                        LidoLendOwnerStub.setMarketSupplyCap.selector, MARKET_ID, caps[i]
                    )
                ),
                "evmScript"
            );
        }
    }

    function test_RevertWhen_SupplyCapMarketIsNotFound() external {
        vm.expectRevert("MARKET_NOT_FOUND");
        factory.createEVMScript(owner, _supplyCapCallData(UNKNOWN_MARKET_ID, NEW_CAP));
    }

    // UnfreezeMarkets

    function test_CreatesUnfreezeMarketsEVMScript() external {
        // one unfreeze call per market regardless of its frozen status
        bool[4] memory frozen = [true, false, true, false];
        bool[4] memory secondFrozen = [true, false, false, true];
        for (uint256 i; i < frozen.length; ++i) {
            controllerStub.setFrozen(frozen[i]);
            secondControllerStub.setFrozen(secondFrozen[i]);

            bytes memory evmScript = factory.createEVMScript(
                owner, _unfreezeCallData(_marketIds(MARKET_ID, SECOND_MARKET_ID))
            );

            bytes[] memory datas = new bytes[](2);
            datas[0] = abi.encodeWithSelector(LidoLendOwnerStub.unfreezeMarket.selector, MARKET_ID);
            datas[1] =
                abi.encodeWithSelector(LidoLendOwnerStub.unfreezeMarket.selector, SECOND_MARKET_ID);
            assertEq(
                evmScript, EVMScripts.encodeCallScript(address(ownerFacade), datas), "evmScript"
            );
        }
    }

    function test_RevertWhen_UnfreezeMarketsListIsEmpty() external {
        vm.expectRevert("EMPTY_MARKETS_LIST");
        factory.createEVMScript(owner, _unfreezeCallData(new bytes32[](0)));
    }

    function test_RevertWhen_UnfreezeMarketIsNotFound() external {
        controllerStub.setFrozen(true);

        vm.expectRevert("MARKET_NOT_FOUND");
        factory.createEVMScript(owner, _unfreezeCallData(_marketIds(MARKET_ID, UNKNOWN_MARKET_ID)));
    }

    // SetFee

    function test_CreatesSetFeeEVMScript() external view {
        uint256[3] memory fees = [uint256(1), NEW_FEE, MAX_FEE];
        for (uint256 i; i < fees.length; ++i) {
            bytes memory evmScript =
                factory.createEVMScript(owner, _setFeeCallData(feeMarketId, fees[i]));

            assertEq(
                evmScript,
                _script(
                    abi.encodeWithSelector(
                        LidoLendOwnerStub.setFee.selector, feeMarketParams, fees[i]
                    )
                ),
                "evmScript"
            );
        }
    }

    function test_CreatesResetFeeToZeroEVMScript() external {
        ownerFacade.setFee(feeMarketParams, NEW_FEE);

        bytes memory evmScript = factory.createEVMScript(owner, _setFeeCallData(feeMarketId, 0));

        assertEq(
            evmScript,
            _script(abi.encodeWithSelector(LidoLendOwnerStub.setFee.selector, feeMarketParams, 0)),
            "evmScript"
        );
    }

    function test_RevertWhen_SetFeeMarketIsNotFound() external {
        // a market with a controller but no core state is still not found
        vm.expectRevert("MARKET_NOT_FOUND");
        factory.createEVMScript(owner, _setFeeCallData(MARKET_ID, NEW_FEE));
    }

    function test_RevertWhen_FeeIsAlreadySet() external {
        vm.expectRevert("FEE_ALREADY_SET");
        factory.createEVMScript(owner, _setFeeCallData(feeMarketId, 0));
    }

    function test_RevertWhen_FeeIsTooHigh() external {
        vm.expectRevert("MAX_FEE_EXCEEDED");
        factory.createEVMScript(owner, _setFeeCallData(feeMarketId, MAX_FEE + 1));
    }

    function test_RevertWhen_FeeIsSetAfterCreation() external {
        bytes memory callData = _setFeeCallData(feeMarketId, NEW_FEE);
        factory.createEVMScript(owner, callData);

        ownerFacade.setFee(feeMarketParams, NEW_FEE);

        vm.expectRevert("FEE_ALREADY_SET");
        factory.createEVMScript(owner, callData);
    }

    // Envelope

    function test_RevertWhen_ActionIsOutOfRange() external {
        // the enum decoder rejects the ordinal before the INVALID_ACTION fallback is reached
        vm.expectRevert(bytes(""));
        factory.createEVMScript(owner, abi.encode(uint8(6), abi.encode(MARKET_ID, NEW_FEE)));

        vm.expectRevert(bytes(""));
        factory.createEVMScript(owner, abi.encode(uint8(255), bytes("")));
    }

    function test_RevertWhen_CallDataIsMalformed() external {
        vm.expectRevert(bytes(""));
        factory.createEVMScript(owner, hex"000000");
    }

    function test_RevertWhen_PayloadIsMalformed() external {
        for (uint8 action; action <= 5; ++action) {
            vm.expectRevert(bytes(""));
            factory.createEVMScript(owner, abi.encode(action, hex"000000"));
        }
    }

    function test_DecodesSetInstantActivationCallData() external view {
        (LidoLendMarketManagerActions.Action action, bytes memory payload) =
            factory.decodeEVMScriptCallData(_instantActivationCallData(MARKET_ID, CALLER, true));
        (bytes32 marketId, address caller, bool enabled) =
            factory.decodeSetInstantActivationPayload(payload);

        assertEq(
            uint8(action), uint8(LidoLendMarketManagerActions.Action.SetInstantActivation), "action"
        );
        assertEq(marketId, MARKET_ID, "marketId");
        assertEq(caller, CALLER, "caller");
        assertTrue(enabled, "enabled");
    }

    function test_DecodesSetCollateralActivationConfigCallData() external view {
        (LidoLendMarketManagerActions.Action action, bytes memory payload) = factory.decodeEVMScriptCallData(
            _activationConfigCallData(MARKET_ID, _activationConfig())
        );
        (bytes32 marketId, ILidoLendMarketController.CollateralActivationConfig memory config) =
            factory.decodeSetCollateralActivationConfigPayload(payload);

        assertEq(
            uint8(action),
            uint8(LidoLendMarketManagerActions.Action.SetCollateralActivationConfig),
            "action"
        );
        assertEq(marketId, MARKET_ID, "marketId");
        assertEq(abi.encode(config), abi.encode(_activationConfig()), "config");
    }

    function test_DecodesSetSettlementConfigCallData() external view {
        ILidoLendMarketController.SettlementConfig memory expected =
            ILidoLendMarketController.SettlementConfig(100, 200, 300, 400);
        (LidoLendMarketManagerActions.Action action, bytes memory payload) =
            factory.decodeEVMScriptCallData(_settlementConfigCallData(MARKET_ID, expected));
        (bytes32 marketId, ILidoLendMarketController.SettlementConfig memory config) =
            factory.decodeSetSettlementConfigPayload(payload);

        assertEq(
            uint8(action), uint8(LidoLendMarketManagerActions.Action.SetSettlementConfig), "action"
        );
        assertEq(marketId, MARKET_ID, "marketId");
        assertEq(abi.encode(config), abi.encode(expected), "config");
    }

    function test_DecodesSetSupplyCapCallData() external view {
        (LidoLendMarketManagerActions.Action action, bytes memory payload) =
            factory.decodeEVMScriptCallData(_supplyCapCallData(MARKET_ID, NEW_CAP));
        (bytes32 marketId, uint256 newCap) = factory.decodeSetSupplyCapPayload(payload);

        assertEq(uint8(action), uint8(LidoLendMarketManagerActions.Action.SetSupplyCap), "action");
        assertEq(marketId, MARKET_ID, "marketId");
        assertEq(newCap, NEW_CAP, "newCap");
    }

    function test_DecodesUnfreezeMarketsCallData() external view {
        (LidoLendMarketManagerActions.Action action, bytes memory payload) = factory.decodeEVMScriptCallData(
            _unfreezeCallData(_marketIds(MARKET_ID, SECOND_MARKET_ID))
        );
        bytes32[] memory marketIds = factory.decodeUnfreezeMarketsPayload(payload);

        assertEq(
            uint8(action), uint8(LidoLendMarketManagerActions.Action.UnfreezeMarkets), "action"
        );
        assertEq(marketIds, _marketIds(MARKET_ID, SECOND_MARKET_ID), "marketIds");
    }

    function test_DecodesSetFeeCallData() external view {
        (LidoLendMarketManagerActions.Action action, bytes memory payload) =
            factory.decodeEVMScriptCallData(_setFeeCallData(feeMarketId, NEW_FEE));
        (bytes32 marketId, uint256 newFee) = factory.decodeSetFeePayload(payload);

        assertEq(uint8(action), uint8(LidoLendMarketManagerActions.Action.SetFee), "action");
        assertEq(marketId, feeMarketId, "marketId");
        assertEq(newFee, NEW_FEE, "newFee");
    }

    function test_RevertWhen_DecodingMalformedCallData() external {
        vm.expectRevert(bytes(""));
        factory.decodeEVMScriptCallData(hex"000000");

        vm.expectRevert(bytes(""));
        factory.decodeEVMScriptCallData(abi.encode(uint8(6), bytes("")));

        vm.expectRevert(bytes(""));
        factory.decodeSetInstantActivationPayload(hex"000000");

        vm.expectRevert(bytes(""));
        factory.decodeSetCollateralActivationConfigPayload(hex"000000");

        vm.expectRevert(bytes(""));
        factory.decodeSetSettlementConfigPayload(hex"000000");

        vm.expectRevert(bytes(""));
        factory.decodeSetSupplyCapPayload(hex"000000");

        vm.expectRevert(bytes(""));
        factory.decodeUnfreezeMarketsPayload(hex"000000");

        vm.expectRevert(bytes(""));
        factory.decodeSetFeePayload(hex"000000");
    }

    function _activationConfig()
        private
        pure
        returns (ILidoLendMarketController.CollateralActivationConfig memory)
    {
        return ILidoLendMarketController.CollateralActivationConfig({
            minActivationDelay: 10,
            maxActivationDelay: 20,
            maxDelayInflow: 30,
            minDepositAmount: 40,
            activatingLockDuration: 50,
            minActivationAmount: 60,
            maxGuardiansQuorumDelay: 30,
            delayPerStrike: 80,
            delayPerSuspect: 90
        });
    }

    /// @dev Every bound at its limit: min == max delay, each duration at the cap, the minimum
    /// amounts at one and the quorum delay disabled
    function _boundaryActivationConfig()
        private
        pure
        returns (ILidoLendMarketController.CollateralActivationConfig memory)
    {
        return ILidoLendMarketController.CollateralActivationConfig({
            minActivationDelay: MAX_DELAY_DURATION,
            maxActivationDelay: MAX_DELAY_DURATION,
            maxDelayInflow: 1,
            minDepositAmount: 1,
            activatingLockDuration: MAX_DELAY_DURATION,
            minActivationAmount: 1,
            maxGuardiansQuorumDelay: 0,
            delayPerStrike: MAX_DELAY_DURATION,
            delayPerSuspect: MAX_DELAY_DURATION
        });
    }

    function _setControllerActivationConfig(
        ILidoLendMarketController.CollateralActivationConfig memory config
    ) private {
        controllerStub.setCollateralActivationConfig(
            abi.decode(
                abi.encode(config), (LidoLendMarketControllerStub.CollateralActivationConfig)
            )
        );
    }

    function _expectActivationConfigRevert(
        ILidoLendMarketController.CollateralActivationConfig memory config,
        string memory reason
    ) private {
        vm.expectRevert(bytes(reason));
        factory.createEVMScript(owner, _activationConfigCallData(MARKET_ID, config));
    }

    function _marketIds(bytes32 a, bytes32 b) private pure returns (bytes32[] memory result) {
        result = new bytes32[](2);
        result[0] = a;
        result[1] = b;
    }

    function _instantActivationCallData(bytes32 marketId, address caller, bool enabled)
        private
        pure
        returns (bytes memory)
    {
        return abi.encode(
            LidoLendMarketManagerActions.Action.SetInstantActivation,
            abi.encode(marketId, caller, enabled)
        );
    }

    function _activationConfigCallData(
        bytes32 marketId,
        ILidoLendMarketController.CollateralActivationConfig memory config
    ) private pure returns (bytes memory) {
        return abi.encode(
            LidoLendMarketManagerActions.Action.SetCollateralActivationConfig,
            abi.encode(marketId, config)
        );
    }

    function _settlementConfigCallData(
        bytes32 marketId,
        ILidoLendMarketController.SettlementConfig memory config
    ) private pure returns (bytes memory) {
        return abi.encode(
            LidoLendMarketManagerActions.Action.SetSettlementConfig, abi.encode(marketId, config)
        );
    }

    function _supplyCapCallData(bytes32 marketId, uint256 cap) private pure returns (bytes memory) {
        return
            abi.encode(LidoLendMarketManagerActions.Action.SetSupplyCap, abi.encode(marketId, cap));
    }

    function _unfreezeCallData(bytes32[] memory marketIds) private pure returns (bytes memory) {
        return
            abi.encode(LidoLendMarketManagerActions.Action.UnfreezeMarkets, abi.encode(marketIds));
    }

    function _setFeeCallData(bytes32 marketId, uint256 fee) private pure returns (bytes memory) {
        return abi.encode(LidoLendMarketManagerActions.Action.SetFee, abi.encode(marketId, fee));
    }

    function _script(bytes memory data) private view returns (bytes memory) {
        return EVMScripts.encodeCallScript(address(ownerFacade), data);
    }
}
