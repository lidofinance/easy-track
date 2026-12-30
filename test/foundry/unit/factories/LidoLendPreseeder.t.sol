// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.6;

import {Test} from "forge-std/Test.sol";
import {
    LidoLendPreseeder
} from "contracts/EVMScriptFactories/lidoLendFactories/LidoLendPreseeder.sol";
import {ILidoLend, ILidoLendERC4626, MarketParams} from "contracts/interfaces/ILidoLend.sol";
import {LidoLendCoreStub} from "contracts/test/LidoLendCoreStub.sol";
import {LidoLendVaultStub} from "contracts/test/LidoLendVaultStub.sol";
import {MockERC20} from "contracts/test/MockERC20.sol";
import {TestHelpers} from "test/foundry/unit/helpers/TestHelpers.sol";

contract LidoLendPreseederTest is Test {
    uint256 internal constant MIN_DEAD_DEPOSIT_SHARES = 1e9;
    uint256 internal constant MIN_VAULT_ASSET_UNITS = 1e6;
    /// @dev `ceil(MIN_DEAD_DEPOSIT_SHARES / 1e6 virtual shares)` against an empty market
    uint256 internal constant MARKET_SUPPLY_ASSETS = 1000;
    address internal constant DEAD_ADDRESS = address(0xdead);

    event ERC20Recovered(address indexed token, address indexed recipient, uint256 amount);

    address internal owner = makeAddr("owner");
    address internal stranger = makeAddr("stranger");
    address internal evmScriptExecutor = makeAddr("evmScriptExecutor");
    address internal recoverer = makeAddr("recoverer");

    MockERC20 internal loanToken;
    MockERC20 internal collateralToken;
    LidoLendCoreStub internal coreStub;
    LidoLendVaultStub internal vaultStub;
    LidoLendPreseeder internal preseeder;

    MarketParams internal marketParams;
    bytes32 internal marketId;

    function setUp() public {
        _setUpMarket(18, 18);

        vm.label(address(loanToken), "loanToken");
        vm.label(address(collateralToken), "collateralToken");
        vm.label(address(coreStub), "coreStub");
        vm.label(address(vaultStub), "vaultStub");
        vm.label(address(preseeder), "preseeder");
    }

    function test_SetsInitialState() external view {
        assertEq(address(preseeder.lidoLend()), address(coreStub), "lidoLend");
        assertEq(preseeder.PRESEED_RECIPIENT(), DEAD_ADDRESS, "PRESEED_RECIPIENT");
        assertTrue(preseeder.hasRole(preseeder.DEFAULT_ADMIN_ROLE(), recoverer), "recoverer admin");
        assertTrue(preseeder.hasRole(preseeder.ERC20_RECOVERER(), recoverer), "recoverer role");
        assertTrue(preseeder.hasRole(preseeder.EXECUTOR_ROLE(), evmScriptExecutor), "executor role");
        assertFalse(
            preseeder.hasRole(preseeder.DEFAULT_ADMIN_ROLE(), evmScriptExecutor), "executor admin"
        );
        assertFalse(
            preseeder.hasRole(preseeder.ERC20_RECOVERER(), evmScriptExecutor), "executor recoverer"
        );
    }

    function test_RevertWhen_LidoLendIsZero() external {
        vm.expectRevert("ZERO_LIDO_LEND");
        new LidoLendPreseeder(ILidoLend(address(0)), evmScriptExecutor, recoverer);
    }

    function test_RevertWhen_EVMScriptExecutorIsZero() external {
        vm.expectRevert("ZERO_EVM_SCRIPT_EXECUTOR");
        new LidoLendPreseeder(ILidoLend(address(coreStub)), address(0), recoverer);
    }

    function test_RevertWhen_RecovererIsZero() external {
        vm.expectRevert("ZERO_RECOVERER");
        new LidoLendPreseeder(ILidoLend(address(coreStub)), evmScriptExecutor, address(0));
    }

    // access control

    function test_RevertWhen_PreseedMarketCalledByStranger() external {
        _fundPreseeder(0);

        vm.expectRevert(TestHelpers.accessRevertMessage(stranger, preseeder.EXECUTOR_ROLE()));
        vm.prank(stranger);
        preseeder.preseedMarket(marketParams, _vault());
    }

    function test_RecovererCanRotateExecutorRole() external {
        bytes32 role = preseeder.EXECUTOR_ROLE();

        vm.prank(recoverer);
        preseeder.grantRole(role, stranger);
        assertTrue(preseeder.hasRole(role, stranger), "granted");

        vm.prank(recoverer);
        preseeder.revokeRole(role, stranger);
        assertFalse(preseeder.hasRole(role, stranger), "revoked");
    }

    function test_RevertWhen_ExecutorGrantsExecutorRole() external {
        bytes32 role = preseeder.EXECUTOR_ROLE();

        vm.expectRevert(
            TestHelpers.accessRevertMessage(evmScriptExecutor, preseeder.DEFAULT_ADMIN_ROLE())
        );
        vm.prank(evmScriptExecutor);
        preseeder.grantRole(role, stranger);
    }

    // previewPreseed

    function test_PreviewsPreseed() external view {
        // an empty 18/18-decimals vault converts dead shares 1:1 to assets
        (uint256 marketSupplyAssets, uint256 vaultAssets) = preseeder.previewPreseed(_vault());

        assertEq(marketSupplyAssets, MARKET_SUPPLY_ASSETS, "marketSupplyAssets");
        assertEq(vaultAssets, MIN_DEAD_DEPOSIT_SHARES, "vaultAssets");
    }

    function test_PreseedAmountsFollowVaultDecimalsOffset() external {
        uint8[4] memory assetDecimals = [18, 8, 6, 6];
        uint8[4] memory vaultDecimals = [18, 18, 18, 16];
        uint256[4] memory expectedVaultAssets = [uint256(1e9), 1e6, 1e6, 1e6];
        for (uint256 i; i < assetDecimals.length; ++i) {
            _setUpMarket(assetDecimals[i], vaultDecimals[i]);

            (uint256 marketSupplyAssets, uint256 vaultAssets) = preseeder.previewPreseed(_vault());
            assertEq(marketSupplyAssets, MARKET_SUPPLY_ASSETS, "marketSupplyAssets");
            assertEq(vaultAssets, expectedVaultAssets[i], "vaultAssets");

            _fundPreseeder(0);
            vm.prank(evmScriptExecutor);
            preseeder.preseedMarket(marketParams, _vault());

            uint256 deadShares = vaultStub.balanceOf(DEAD_ADDRESS);
            assertGe(deadShares, MIN_DEAD_DEPOSIT_SHARES, "dead vault shares");
            assertGe(vaultStub.convertToAssets(deadShares), MIN_VAULT_ASSET_UNITS, "dead assets");
            assertEq(loanToken.balanceOf(address(preseeder)), 0, "preseeder balance");
        }
    }

    // validatePreseed

    function test_ValidatesPreseederFunding() external {
        vm.expectRevert("INSUFFICIENT_ASSET_BALANCE");
        preseeder.validatePreseed(marketParams, _vault());

        uint256 requiredAssets = _requiredAssets();
        loanToken.mint(address(preseeder), requiredAssets - 1);
        vm.expectRevert("INSUFFICIENT_ASSET_BALANCE");
        preseeder.validatePreseed(marketParams, _vault());

        loanToken.mint(address(preseeder), 1);
        preseeder.validatePreseed(marketParams, _vault());
        assertEq(loanToken.balanceOf(address(preseeder)), requiredAssets, "exact balance");
    }

    function test_RevertWhen_PreseedExceedsVaultMaxDeposit() external {
        uint256 requiredAssets = _requiredAssets();
        _fundPreseeder(0);

        uint256[2] memory maxDeposits = [uint256(0), requiredAssets - 1];
        for (uint256 i; i < maxDeposits.length; ++i) {
            vaultStub.setMaxDeposit(maxDeposits[i]);

            vm.expectRevert("PRESEED_EXCEEDS_MAX_DEPOSIT");
            preseeder.validatePreseed(marketParams, _vault());
        }
    }

    function test_PreseedsUpToVaultMaxDeposit() external {
        _fundPreseeder(0);
        vaultStub.setMaxDeposit(_requiredAssets());

        vm.prank(evmScriptExecutor);
        preseeder.preseedMarket(marketParams, _vault());

        assertEq(coreStub.supplyShares(marketId, DEAD_ADDRESS), MIN_DEAD_DEPOSIT_SHARES, "shares");
    }

    function test_ValidatesUncreatedMarket() external {
        // a not-yet-created market reads as empty, so factories can validate before createMarket;
        // the core's supply enforces its existence at preseed time
        MarketParams memory uncreatedParams = marketParams;
        uncreatedParams.lltv = 0.7e18;
        vaultStub.setMarketId(keccak256(abi.encode(uncreatedParams)));
        _fundPreseeder(0);

        preseeder.validatePreseed(uncreatedParams, _vault());

        vm.expectRevert("MARKET_NOT_CREATED");
        vm.prank(evmScriptExecutor);
        preseeder.preseedMarket(uncreatedParams, _vault());
    }

    // preseedMarket

    function test_PreseedsMarket() external {
        (uint256 marketSupplyAssets, uint256 vaultAssets) = preseeder.previewPreseed(_vault());
        _fundPreseeder(0);

        vm.prank(evmScriptExecutor);
        preseeder.preseedMarket(marketParams, _vault());

        uint256 deadShares = vaultStub.balanceOf(DEAD_ADDRESS);
        assertEq(
            coreStub.supplyShares(marketId, DEAD_ADDRESS), MIN_DEAD_DEPOSIT_SHARES, "market shares"
        );
        assertGe(deadShares, MIN_DEAD_DEPOSIT_SHARES, "vault shares");
        assertGe(vaultStub.convertToAssets(deadShares), MIN_VAULT_ASSET_UNITS, "vault assets");
        assertEq(loanToken.balanceOf(address(preseeder)), 0, "preseeder balance");
        assertEq(loanToken.balanceOf(address(coreStub)), marketSupplyAssets, "core balance");
        assertEq(loanToken.balanceOf(address(vaultStub)), vaultAssets, "vault balance");
        assertEq(loanToken.allowance(address(preseeder), address(coreStub)), 0, "core allowance");
        assertEq(loanToken.allowance(address(preseeder), address(vaultStub)), 0, "vault allowance");
    }

    function test_PreseedKeepsExcessBalance() external {
        uint256 excess = 12345;
        _fundPreseeder(excess);

        vm.prank(evmScriptExecutor);
        preseeder.preseedMarket(marketParams, _vault());

        assertEq(loanToken.balanceOf(address(preseeder)), excess, "preseeder balance");
    }

    function test_PreseedsWithApproveWithoutReturnValue() external {
        _fundPreseeder(0);
        loanToken.setApproveReturnsNoData(true);

        vm.prank(evmScriptExecutor);
        preseeder.preseedMarket(marketParams, _vault());

        assertEq(
            coreStub.supplyShares(marketId, DEAD_ADDRESS), MIN_DEAD_DEPOSIT_SHARES, "market shares"
        );
        assertGe(vaultStub.balanceOf(DEAD_ADDRESS), MIN_DEAD_DEPOSIT_SHARES, "vault shares");
    }

    function test_RevertWhen_PreseederBalanceIsInsufficient() external {
        loanToken.mint(address(preseeder), _requiredAssets() - 1);

        vm.expectRevert("INSUFFICIENT_ASSET_BALANCE");
        vm.prank(evmScriptExecutor);
        preseeder.preseedMarket(marketParams, _vault());
    }

    function test_RevertWhen_MarketIsNotEmpty() external {
        loanToken.mint(address(this), 1);
        loanToken.approve(address(coreStub), 1);
        coreStub.supply(_toCoreParams(marketParams), 1, 0, address(this), "");
        _fundPreseeder(0);

        vm.expectRevert("MARKET_NOT_EMPTY");
        preseeder.validatePreseed(marketParams, _vault());

        vm.expectRevert("MARKET_NOT_EMPTY");
        vm.prank(evmScriptExecutor);
        preseeder.preseedMarket(marketParams, _vault());
    }

    function test_RevertWhen_VaultIsNotEmpty() external {
        loanToken.mint(address(this), 1);
        loanToken.approve(address(vaultStub), 1);
        vaultStub.mint(1, address(this));
        _fundPreseeder(0);

        vm.expectRevert("VAULT_NOT_EMPTY");
        vm.prank(evmScriptExecutor);
        preseeder.preseedMarket(marketParams, _vault());
    }

    function test_RevertWhen_VaultMintsFewerSharesThanMinimumAssetUnitsRequire() external {
        vaultStub.setDecimals(24);
        assertGt(vaultStub.previewDeposit(MIN_VAULT_ASSET_UNITS), MIN_DEAD_DEPOSIT_SHARES);
        vaultStub.setDepositSharesOverride(MIN_DEAD_DEPOSIT_SHARES);
        _fundPreseeder(0);

        vm.expectRevert("VAULT_SHARES_TOO_LOW");
        vm.prank(evmScriptExecutor);
        preseeder.preseedMarket(marketParams, _vault());
    }

    function test_RevertWhen_VaultIsZero() external {
        vm.expectRevert("ZERO_VAULT");
        vm.prank(evmScriptExecutor);
        preseeder.preseedMarket(marketParams, ILidoLendERC4626(address(0)));
    }

    function test_RevertWhen_VaultCoreMismatches() external {
        vaultStub.setLidoLend(owner);

        vm.expectRevert("LIDO_LEND_MISMATCH");
        vm.prank(evmScriptExecutor);
        preseeder.preseedMarket(marketParams, _vault());
    }

    function test_RevertWhen_VaultMarketMismatches() external {
        vaultStub.setMarketId(bytes32(uint256(123)));

        vm.expectRevert("MARKET_ID_MISMATCH");
        vm.prank(evmScriptExecutor);
        preseeder.preseedMarket(marketParams, _vault());
    }

    function test_RevertWhen_VaultAssetMismatches() external {
        vaultStub.setAsset(address(collateralToken));

        vm.expectRevert("VAULT_ASSET_MISMATCH");
        vm.prank(evmScriptExecutor);
        preseeder.preseedMarket(marketParams, _vault());
    }

    // recoverERC20

    function test_RecoversERC20() external {
        loanToken.mint(address(preseeder), 1000);

        vm.expectEmit(true, true, false, true, address(preseeder));
        emit ERC20Recovered(address(loanToken), stranger, 600);
        vm.prank(recoverer);
        preseeder.recoverERC20(address(loanToken), stranger, 600);

        assertEq(loanToken.balanceOf(stranger), 600, "recipient balance");
        assertEq(loanToken.balanceOf(address(preseeder)), 400, "preseeder balance");
    }

    function test_RevertWhen_RecoverERC20CalledByNonRecoverer() external {
        loanToken.mint(address(preseeder), 1000);
        address[2] memory callers = [stranger, evmScriptExecutor];
        for (uint256 i; i < callers.length; ++i) {
            vm.expectRevert(
                TestHelpers.accessRevertMessage(callers[i], preseeder.ERC20_RECOVERER())
            );
            vm.prank(callers[i]);
            preseeder.recoverERC20(address(loanToken), stranger, 1000);
        }
    }

    function test_RevertWhen_RecoverRecipientIsZero() external {
        loanToken.mint(address(preseeder), 1000);

        vm.expectRevert(LidoLendPreseeder.ZeroRecipient.selector);
        vm.prank(recoverer);
        preseeder.recoverERC20(address(loanToken), address(0), 1000);
    }

    /// @dev Deploys a created market, its empty vault and an unfunded preseeder
    function _setUpMarket(uint8 assetDecimals, uint8 vaultDecimals) private {
        loanToken = new MockERC20(assetDecimals);
        collateralToken = new MockERC20(18);
        marketParams = MarketParams(
            address(loanToken),
            address(collateralToken),
            makeAddr("oracle"),
            makeAddr("irm"),
            0.8e18
        );
        marketId = keccak256(abi.encode(marketParams));

        coreStub = new LidoLendCoreStub();
        coreStub.activateMarket(marketId, _toCoreParams(marketParams), false);

        vaultStub = new LidoLendVaultStub();
        vaultStub.setLidoLend(address(coreStub));
        vaultStub.setMarketId(marketId);
        vaultStub.setAsset(address(loanToken));
        vaultStub.setDecimals(vaultDecimals);

        preseeder =
            new LidoLendPreseeder(ILidoLend(address(coreStub)), evmScriptExecutor, recoverer);
    }

    function _vault() private view returns (ILidoLendERC4626) {
        return ILidoLendERC4626(address(vaultStub));
    }

    function _requiredAssets() private view returns (uint256) {
        (uint256 marketSupplyAssets, uint256 vaultAssets) = preseeder.previewPreseed(_vault());
        return marketSupplyAssets + vaultAssets;
    }

    function _fundPreseeder(uint256 excess) private {
        loanToken.mint(address(preseeder), _requiredAssets() + excess);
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
}
