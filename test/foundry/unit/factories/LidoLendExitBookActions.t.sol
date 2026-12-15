// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.6;

import {Test} from "forge-std/Test.sol";
import {
    LidoLendExitBookActions
} from "contracts/EVMScriptFactories/lidoLendFactories/LidoLendExitBookActions.sol";
import {MarketParams} from "contracts/interfaces/ILidoLend.sol";
import {Erc4626ExitBookStub} from "contracts/test/Erc4626ExitBookStub.sol";
import {LidoLendCoreStub} from "contracts/test/LidoLendCoreStub.sol";
import {MorphoExitBookStub} from "contracts/test/MorphoExitBookStub.sol";
import {Arrays} from "test/foundry/unit/helpers/Arrays.sol";
import {EVMScripts} from "test/foundry/unit/helpers/EVMScripts.sol";

contract LidoLendExitBookActionsTest is Test {
    address internal owner = makeAddr("owner");
    address internal stranger = makeAddr("stranger");
    address internal vault = makeAddr("vault");
    address internal secondVault = makeAddr("secondVault");

    LidoLendCoreStub internal coreStub;
    MorphoExitBookStub internal morphoExitBookStub;
    Erc4626ExitBookStub internal erc4626ExitBookStub;
    LidoLendExitBookActions internal factory;

    MarketParams internal marketParams = MarketParams(
        address(uint160(1)), address(uint160(2)), address(uint160(3)), address(uint160(4)), 0.8e18
    );
    MarketParams internal secondMarketParams = MarketParams(
        address(uint160(5)), address(uint160(6)), address(uint160(7)), address(uint160(8)), 0.9e18
    );
    MarketParams internal unknownMarketParams = MarketParams(
        address(uint160(9)),
        address(uint160(10)),
        address(uint160(11)),
        address(uint160(12)),
        0.7e18
    );

    function setUp() public {
        coreStub = new LidoLendCoreStub();
        _activateMarket(marketParams);
        _activateMarket(secondMarketParams);

        morphoExitBookStub = new MorphoExitBookStub();
        morphoExitBookStub.setMorpho(address(coreStub));
        erc4626ExitBookStub = new Erc4626ExitBookStub();

        factory = new LidoLendExitBookActions(
            owner, address(morphoExitBookStub), address(erc4626ExitBookStub)
        );

        vm.label(address(coreStub), "coreStub");
        vm.label(address(morphoExitBookStub), "morphoExitBookStub");
        vm.label(address(erc4626ExitBookStub), "erc4626ExitBookStub");
        vm.label(address(factory), "lidoLendExitBookActions");
    }

    function test_SetsInitialState() external view {
        assertEq(factory.trustedCaller(), owner, "trustedCaller");
        assertEq(factory.morphoExitBook(), address(morphoExitBookStub), "morphoExitBook");
        assertEq(factory.erc4626ExitBook(), address(erc4626ExitBookStub), "erc4626ExitBook");
    }

    function test_RevertWhen_TrustedCallerIsZero() external {
        vm.expectRevert("TRUSTED_CALLER_IS_ZERO_ADDRESS");
        new LidoLendExitBookActions(
            address(0), address(morphoExitBookStub), address(erc4626ExitBookStub)
        );
    }

    function test_RevertWhen_MorphoExitBookIsZero() external {
        vm.expectRevert("ZERO_EXIT_BOOK");
        new LidoLendExitBookActions(owner, address(0), address(erc4626ExitBookStub));
    }

    function test_RevertWhen_Erc4626ExitBookIsZero() external {
        vm.expectRevert("ZERO_EXIT_BOOK");
        new LidoLendExitBookActions(owner, address(morphoExitBookStub), address(0));
    }

    function test_RevertWhen_CreateEVMScriptCalledByStranger() external {
        vm.expectRevert("CALLER_IS_FORBIDDEN");
        factory.createEVMScript(stranger, _morphoCallData(_list(marketParams), true));
    }

    // SetMorphoExitBookAllowed

    function test_CreatesSetMorphoExitBookAllowedEVMScript() external view {
        bool[2] memory allowedValues = [true, false];
        for (uint256 i; i < allowedValues.length; ++i) {
            bool allowed = allowedValues[i];
            bytes memory evmScript = factory.createEVMScript(
                owner, _morphoCallData(_list(marketParams, secondMarketParams), allowed)
            );

            bytes[] memory datas = new bytes[](2);
            datas[0] = _setMarketAllowedData(marketParams, allowed);
            datas[1] = _setMarketAllowedData(secondMarketParams, allowed);
            assertEq(
                evmScript,
                EVMScripts.encodeCallScript(address(morphoExitBookStub), datas),
                "evmScript"
            );
        }
    }

    function test_CreatesSetMorphoExitBookAllowedEVMScriptForOneMarket() external view {
        bytes memory evmScript =
            factory.createEVMScript(owner, _morphoCallData(_list(marketParams), true));

        assertEq(
            evmScript,
            EVMScripts.encodeCallScript(
                address(morphoExitBookStub), _setMarketAllowedData(marketParams, true)
            ),
            "evmScript"
        );
    }

    function test_RevertWhen_MarketsListIsEmpty() external {
        vm.expectRevert("EMPTY_MARKETS_LIST");
        factory.createEVMScript(owner, _morphoCallData(new MarketParams[](0), true));
    }

    function test_RevertWhen_MarketIsNotFound() external {
        vm.expectRevert("MARKET_NOT_FOUND");
        factory.createEVMScript(owner, _morphoCallData(_list(unknownMarketParams), true));
    }

    function test_RevertWhen_LastMarketIsNotFound() external {
        vm.expectRevert("MARKET_NOT_FOUND");
        factory.createEVMScript(
            owner, _morphoCallData(_list(marketParams, unknownMarketParams), false)
        );
    }

    function test_CreatesEVMScriptOnceMarketIsActivated() external {
        bytes memory callData = _morphoCallData(_list(unknownMarketParams), true);
        vm.expectRevert("MARKET_NOT_FOUND");
        factory.createEVMScript(owner, callData);

        _activateMarket(unknownMarketParams);

        assertEq(
            factory.createEVMScript(owner, callData),
            EVMScripts.encodeCallScript(
                address(morphoExitBookStub), _setMarketAllowedData(unknownMarketParams, true)
            ),
            "evmScript"
        );
    }

    // SetErc4626ExitBookAllowed

    function test_CreatesSetErc4626ExitBookAllowedEVMScript() external view {
        bool[2] memory allowedValues = [true, false];
        for (uint256 i; i < allowedValues.length; ++i) {
            bool allowed = allowedValues[i];
            bytes memory evmScript = factory.createEVMScript(
                owner, _erc4626CallData(Arrays.list(vault, secondVault), allowed)
            );

            bytes[] memory datas = new bytes[](2);
            datas[0] = _setVaultAllowedData(vault, allowed);
            datas[1] = _setVaultAllowedData(secondVault, allowed);
            assertEq(
                evmScript,
                EVMScripts.encodeCallScript(address(erc4626ExitBookStub), datas),
                "evmScript"
            );
        }
    }

    function test_RevertWhen_VaultsListIsEmpty() external {
        vm.expectRevert("EMPTY_VAULTS");
        factory.createEVMScript(owner, _erc4626CallData(new address[](0), true));
    }

    function test_RevertWhen_VaultIsZero() external {
        vm.expectRevert("ZERO_VAULT");
        factory.createEVMScript(owner, _erc4626CallData(Arrays.list(vault, address(0)), true));
    }

    // Envelope

    function test_RevertWhen_ActionIsOutOfRange() external {
        // ordinal 2 was the removed service-fee action; the enum decoder rejects it before the
        // INVALID_ACTION fallback is reached
        vm.expectRevert(bytes(""));
        factory.createEVMScript(owner, abi.encode(uint8(2), abi.encode(owner, uint256(0))));

        vm.expectRevert(bytes(""));
        factory.createEVMScript(owner, abi.encode(uint8(255), bytes("")));
    }

    function test_RevertWhen_CallDataIsMalformed() external {
        vm.expectRevert(bytes(""));
        factory.createEVMScript(owner, hex"000000");
    }

    function test_RevertWhen_PayloadIsMalformed() external {
        for (uint8 action; action <= 1; ++action) {
            vm.expectRevert(bytes(""));
            factory.createEVMScript(owner, abi.encode(action, hex"000000"));
        }
    }

    function test_DecodesSetMorphoExitBookAllowedCallData() external view {
        (LidoLendExitBookActions.Action action, bytes memory payload) = factory.decodeEVMScriptCallData(
            _morphoCallData(_list(marketParams, secondMarketParams), true)
        );
        (MarketParams[] memory marketParamsList, bool allowed) =
            factory.decodeSetMorphoExitBookAllowedPayload(payload);

        assertEq(
            uint8(action), uint8(LidoLendExitBookActions.Action.SetMorphoExitBookAllowed), "action"
        );
        assertEq(
            abi.encode(marketParamsList),
            abi.encode(_list(marketParams, secondMarketParams)),
            "marketParamsList"
        );
        assertTrue(allowed, "allowed");
    }

    function test_DecodesSetErc4626ExitBookAllowedCallData() external view {
        (LidoLendExitBookActions.Action action, bytes memory payload) =
            factory.decodeEVMScriptCallData(_erc4626CallData(Arrays.list(vault, secondVault), true));
        (address[] memory vaults, bool allowed) =
            factory.decodeSetErc4626ExitBookAllowedPayload(payload);

        assertEq(
            uint8(action), uint8(LidoLendExitBookActions.Action.SetErc4626ExitBookAllowed), "action"
        );
        assertEq(vaults, Arrays.list(vault, secondVault), "vaults");
        assertTrue(allowed, "allowed");
    }

    function test_RevertWhen_DecodingMalformedCallData() external {
        vm.expectRevert(bytes(""));
        factory.decodeEVMScriptCallData(hex"000000");

        vm.expectRevert(bytes(""));
        factory.decodeEVMScriptCallData(abi.encode(uint8(2), bytes("")));

        vm.expectRevert(bytes(""));
        factory.decodeSetMorphoExitBookAllowedPayload(hex"000000");

        vm.expectRevert(bytes(""));
        factory.decodeSetErc4626ExitBookAllowedPayload(hex"000000");
    }

    function _activateMarket(MarketParams memory params) private {
        coreStub.activateMarket(keccak256(abi.encode(params)), _toCoreParams(params), false);
    }

    function _toCoreParams(MarketParams memory params)
        private
        pure
        returns (LidoLendCoreStub.MarketParams memory)
    {
        return LidoLendCoreStub.MarketParams(
            params.loanToken, params.collateralToken, params.oracle, params.irm, params.lltv
        );
    }

    function _list(MarketParams memory a) private pure returns (MarketParams[] memory result) {
        result = new MarketParams[](1);
        result[0] = a;
    }

    function _list(MarketParams memory a, MarketParams memory b)
        private
        pure
        returns (MarketParams[] memory result)
    {
        result = new MarketParams[](2);
        result[0] = a;
        result[1] = b;
    }

    function _morphoCallData(MarketParams[] memory marketParamsList, bool allowed)
        private
        pure
        returns (bytes memory)
    {
        return abi.encode(
            LidoLendExitBookActions.Action.SetMorphoExitBookAllowed,
            abi.encode(marketParamsList, allowed)
        );
    }

    function _erc4626CallData(address[] memory vaults, bool allowed)
        private
        pure
        returns (bytes memory)
    {
        return abi.encode(
            LidoLendExitBookActions.Action.SetErc4626ExitBookAllowed, abi.encode(vaults, allowed)
        );
    }

    function _setMarketAllowedData(MarketParams memory params, bool allowed)
        private
        pure
        returns (bytes memory)
    {
        return abi.encodeWithSelector(MorphoExitBookStub.setMarketAllowed.selector, params, allowed);
    }

    function _setVaultAllowedData(address vaultAddress, bool allowed)
        private
        pure
        returns (bytes memory)
    {
        return abi.encodeWithSelector(
            Erc4626ExitBookStub.setVaultAllowed.selector, vaultAddress, allowed
        );
    }
}
