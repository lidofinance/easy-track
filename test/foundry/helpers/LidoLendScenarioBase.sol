// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity ^0.8.25;

import {EasyTrackScenarioBase} from "test/foundry/helpers/EasyTrackScenarioBase.sol";
import {
    IAdaptiveCurveIrm,
    ICircuitBreaker,
    IErc4626ExitBook,
    IGuardianSignals,
    IIrmRouter,
    ILidoLendCore,
    ILidoLendERC4626,
    ILidoLendMarketController,
    ILidoLendMarketFactory,
    ILidoLendOwner,
    ILidoLendPreseeder,
    IMorphoExitBook,
    IRiskStewardDashboard,
    MarketParams
} from "test/foundry/interfaces/LidoLend.sol";

/// @notice Harness for the Lido Lend scenarios: the live Lido Lend protocol and its `weth-wsteth`
///         market, driven through the deployed Easy Track, whose executor holds the protocol roles
///         and administers the CircuitBreaker. The protocol addresses are the constructor
///         arguments `deployed-<chain>.json` records for the deployed Lido Lend factories. A test
///         deploys a fresh factory from the `forge build` artifacts, registers it as Voting and
///         drives it. Skipped on a chain whose artifact has no Lido Lend factories or whose core
///         has no `weth-wsteth` market.
abstract contract LidoLendScenarioBase is EasyTrackScenarioBase {
    /// @dev `weth-wsteth`, deployed by the market factory in tx 0x3402643d…40a9 at block 26406479
    bytes32 internal constant MARKET_ID =
        0xe4af8961b4e5a779b85d8c461be1007e4b78a7933976e0a5f23121682020de29;
    /// @dev Its ERC-4626 wrapper, deployed in the same transaction
    address internal constant MARKET_VAULT = 0xd8765FA896be3D30A49B9a7d95453E34E2c7A056;

    /// @dev The artifact entries whose constructor arguments hold the protocol addresses
    string internal constant ACTIVATE_MARKET_KEY = "LidoLendActivateMarket";
    string internal constant EXIT_BOOK_ACTIONS_KEY = "LidoLendExitBookActions";
    string internal constant PRESEEDER_KEY = "LidoLendPreseeder";

    ILidoLendCore internal core;
    ILidoLendOwner internal lidoLendOwner;
    IIrmRouter internal irmRouter;
    IAdaptiveCurveIrm internal adaptiveCurveIrm;
    ILidoLendMarketFactory internal marketFactory;
    ICircuitBreaker internal circuitBreaker;
    IRiskStewardDashboard internal dashboard;
    ILidoLendPreseeder internal preseeder;
    /// @dev The preseeder's ERC20_RECOVERER
    address internal preseedRecoverer;
    IMorphoExitBook internal morphoExitBook;
    IErc4626ExitBook internal erc4626ExitBook;

    MarketParams internal marketParams;
    ILidoLendMarketController internal controller;
    IGuardianSignals internal guardianSignals;

    function setUp() public virtual {
        _forkAndInitialize();

        string memory json = vm.readFile(config.artifact);
        vm.skip(
            !vm.keyExistsJson(json, string.concat('.["', ACTIVATE_MARKET_KEY, '"]')),
            string.concat("no Lido Lend factories in ", config.artifact)
        );

        lidoLendOwner = ILidoLendOwner(_constructorArg(json, ACTIVATE_MARKET_KEY, 1));
        irmRouter = IIrmRouter(_constructorArg(json, ACTIVATE_MARKET_KEY, 2));
        adaptiveCurveIrm = IAdaptiveCurveIrm(_constructorArg(json, ACTIVATE_MARKET_KEY, 3));
        marketFactory = ILidoLendMarketFactory(_constructorArg(json, ACTIVATE_MARKET_KEY, 4));
        circuitBreaker = ICircuitBreaker(_constructorArg(json, ACTIVATE_MARKET_KEY, 5));
        dashboard = IRiskStewardDashboard(_constructorArg(json, ACTIVATE_MARKET_KEY, 6));
        preseeder = ILidoLendPreseeder(_constructorArg(json, ACTIVATE_MARKET_KEY, 7));
        core = ILidoLendCore(_constructorArg(json, PRESEEDER_KEY, 0));
        preseedRecoverer = _constructorArg(json, PRESEEDER_KEY, 2);
        morphoExitBook = IMorphoExitBook(_constructorArg(json, EXIT_BOOK_ACTIONS_KEY, 1));
        erc4626ExitBook = IErc4626ExitBook(_constructorArg(json, EXIT_BOOK_ACTIONS_KEY, 2));

        vm.skip(
            core.marketController(MARKET_ID) == address(0),
            "the core has no weth-wsteth market on this chain"
        );

        marketParams = core.idToMarketParams(MARKET_ID);
        controller = ILidoLendMarketController(core.marketController(MARKET_ID));
        guardianSignals = IGuardianSignals(controller.guardianSignals());
        creator = makeAddr("trustedCaller");

        vm.label(address(core), "LidoLend");
        vm.label(address(lidoLendOwner), "LidoLendOwner");
        vm.label(address(irmRouter), "IrmRouter");
        vm.label(address(adaptiveCurveIrm), "AdaptiveCurveIrm");
        vm.label(address(marketFactory), "LidoLendMarketFactory");
        vm.label(address(circuitBreaker), "CircuitBreaker");
        vm.label(address(dashboard), "RiskStewardDashboard");
        vm.label(address(preseeder), "LidoLendPreseeder");
        vm.label(address(morphoExitBook), "MorphoExitBook");
        vm.label(address(erc4626ExitBook), "Erc4626ExitBook");
        vm.label(address(controller), "weth-wsteth controller");
        vm.label(address(guardianSignals), "weth-wsteth GuardianSignals");
        vm.label(MARKET_VAULT, "weth-wsteth vault");

        // The id the factories derive, keccak256 of the encoded params, is the one the market's
        // own contracts were deployed with
        assertEq(keccak256(abi.encode(marketParams)), MARKET_ID, "setup: market id of params");
        assertEq(controller.marketId(), MARKET_ID, "setup: controller market id");
        assertEq(ILidoLendERC4626(MARKET_VAULT).marketId(), MARKET_ID, "setup: vault market id");
    }

    // --- factory under test ---

    /// @dev Deploy the factory under test from its artifact and register it with `permissions`
    function _deployAndRegisterFactory(
        string memory name,
        bytes memory constructorArgs,
        bytes memory permissions
    ) internal {
        evmScriptFactory = _deployArtifact(name, constructorArgs);
        _registerFactory(evmScriptFactory, permissions);
    }

    /// @dev The calldata of an action factory: the action ordinal and its encoded payload
    function _actionCallData(uint8 action, bytes memory payload)
        internal
        pure
        returns (bytes memory)
    {
        return abi.encode(action, payload);
    }

    /// @dev Create a motion for the factory under test, assert nothing changed while it waits,
    ///      and enact it
    function _createAndEnact(bytes memory callData) internal {
        uint256 motionsBefore = easyTrack.getMotions().length;
        uint256 motionId = _createMotion(callData);

        assertEq(easyTrack.getMotions().length, motionsBefore + 1, "motions after creation");

        _enactMotion(motionId, callData);

        assertEq(easyTrack.getMotions().length, motionsBefore, "motions after enactment");
    }

    /// @dev Wait for the motion's duration and expect its enactment to revert with `reason`
    function _expectEnactRevert(uint256 motionId, bytes memory callData, bytes memory reason)
        internal
    {
        _passMotionDuration();

        vm.prank(stranger);
        vm.expectRevert(reason);
        easyTrack.enactMotion(motionId, callData);
    }

    // --- artifact ---

    function _constructorArg(string memory json, string memory key, uint256 index)
        private
        pure
        returns (address)
    {
        return vm.parseJsonAddress(
            json, string.concat('.["', key, '"].constructorArgs[', vm.toString(index), "]")
        );
    }
}
