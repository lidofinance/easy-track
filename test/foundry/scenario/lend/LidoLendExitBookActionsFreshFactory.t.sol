// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity ^0.8.25;

import {LidoLendScenarioBase} from "test/foundry/helpers/LidoLendScenarioBase.sol";
import {
    IErc4626ExitBook,
    IMorphoExitBook,
    MarketParams
} from "test/foundry/interfaces/LidoLend.sol";

/// @notice A fresh `LidoLendExitBookActions` from the `forge build` artifacts over the live exit
///         books, registered in the deployed Easy Track, whose executor holds
///         `ALLOWLIST_MANAGER_ROLE` on both. Allow-lists the `weth-wsteth` market and its vault
///         and takes them off again, each book independently of the other.
contract LidoLendExitBookActionsFreshFactoryTest is LidoLendScenarioBase {
    uint8 internal constant SET_MORPHO_EXIT_BOOK_ALLOWED = 0;
    uint8 internal constant SET_ERC4626_EXIT_BOOK_ALLOWED = 1;

    function setUp() public override {
        super.setUp();

        _deployAndRegisterFactory(
            "LidoLendExitBookActions",
            abi.encode(creator, morphoExitBook, erc4626ExitBook),
            abi.encodePacked(
                morphoExitBook,
                IMorphoExitBook.setMarketAllowed.selector,
                erc4626ExitBook,
                IErc4626ExitBook.setVaultAllowed.selector
            )
        );
    }

    function testFork_AllowsThenDisallowsMarketAndVault() external {
        // Start from both off, whatever the books hold today
        _setMorphoAllowed(false);
        _setErc4626Allowed(false);

        _createAndEnact(_morphoCallData(true));

        assertTrue(morphoExitBook.isMarketAllowed(MARKET_ID), "market after allowing");
        assertFalse(erc4626ExitBook.isVaultAllowed(MARKET_VAULT), "vault after allowing market");

        _createAndEnact(_erc4626CallData(true));

        assertTrue(morphoExitBook.isMarketAllowed(MARKET_ID), "market after allowing vault");
        assertTrue(erc4626ExitBook.isVaultAllowed(MARKET_VAULT), "vault after allowing");

        _createAndEnact(_morphoCallData(false));

        assertFalse(morphoExitBook.isMarketAllowed(MARKET_ID), "market after disallowing");
        assertTrue(erc4626ExitBook.isVaultAllowed(MARKET_VAULT), "vault after disallowing market");

        _createAndEnact(_erc4626CallData(false));

        assertFalse(morphoExitBook.isMarketAllowed(MARKET_ID), "market after disallowing vault");
        assertFalse(erc4626ExitBook.isVaultAllowed(MARKET_VAULT), "vault after disallowing");
    }

    /// @dev A market the core never created has no id the Morpho book could allow
    function testFork_RevertWhen_MarketNotCreated() external {
        MarketParams memory unknown = marketParams;
        unknown.lltv += 1;

        MarketParams[] memory markets = new MarketParams[](1);
        markets[0] = unknown;

        vm.prank(creator);
        vm.expectRevert("MARKET_NOT_FOUND");
        easyTrack.createMotion(
            evmScriptFactory,
            _actionCallData(SET_MORPHO_EXIT_BOOK_ALLOWED, abi.encode(markets, true))
        );
    }

    function _morphoCallData(bool allowed) private view returns (bytes memory) {
        MarketParams[] memory markets = new MarketParams[](1);
        markets[0] = marketParams;

        return _actionCallData(SET_MORPHO_EXIT_BOOK_ALLOWED, abi.encode(markets, allowed));
    }

    function _erc4626CallData(bool allowed) private pure returns (bytes memory) {
        address[] memory vaults = new address[](1);
        vaults[0] = MARKET_VAULT;

        return _actionCallData(SET_ERC4626_EXIT_BOOK_ALLOWED, abi.encode(vaults, allowed));
    }

    /// @dev Set the Morpho book directly as the executor, a precondition only
    function _setMorphoAllowed(bool allowed) private {
        vm.prank(evmScriptExecutor);
        morphoExitBook.setMarketAllowed(marketParams, allowed);
    }

    /// @dev Set the ERC-4626 book directly as the executor, a precondition only
    function _setErc4626Allowed(bool allowed) private {
        vm.prank(evmScriptExecutor);
        erc4626ExitBook.setVaultAllowed(MARKET_VAULT, allowed);
    }
}
