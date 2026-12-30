// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity ^0.8.25;

// -----------------------------------------------------------------------------
// The Lido Lend contracts the Lido Lend factories drive, with the reads the scenarios assert on
// and the state-construction surface they need: deploying an inert market, banning an account,
// freezing and pausing a market. Names and struct layouts match contracts/interfaces/ILidoLend.sol
// and the ABIs under interfaces/.
// -----------------------------------------------------------------------------

/// @notice A market's identity, `keccak256(abi.encode(params))` is its id
struct MarketParams {
    address loanToken;
    address collateralToken;
    address oracle;
    address irm;
    uint256 lltv;
}

struct Market {
    uint128 totalSupplyAssets;
    uint128 totalSupplyShares;
    uint128 totalBorrowAssets;
    uint128 totalBorrowShares;
    uint128 lastUpdate;
    uint128 fee;
}

struct CollateralActivationConfig {
    uint40 minActivationDelay;
    uint40 maxActivationDelay;
    uint128 maxDelayInflow;
    uint128 minDepositAmount;
    uint40 activatingLockDuration;
    uint128 minActivationAmount;
    uint40 maxGuardiansQuorumDelay;
    uint40 delayPerStrike;
    uint40 delayPerSuspect;
}

struct SettlementConfig {
    uint16 sliceFloorBps;
    uint96 sliceFloorAssets;
    uint96 fullCutBelowCollateral;
    uint16 ltvStepBps;
}

/// @notice The Lido Lend core, a Morpho Blue fork
interface ILidoLendCore {
    function market(bytes32 marketId) external view returns (Market memory);

    function marketController(bytes32 marketId) external view returns (address);

    function idToMarketParams(bytes32 marketId) external view returns (MarketParams memory);

    function isSettlementEnabled(bytes32 marketId) external view returns (bool);

    function position(bytes32 marketId, address account)
        external
        view
        returns (uint256 supplyShares, uint128 borrowShares, uint128 collateral);

    function accrueInterest(MarketParams calldata marketParams) external;
}

/// @notice LidoLendOwner, the facade that owns the core and manages the markets' controllers and
///         guardian registries
interface ILidoLendOwner {
    function createMarket(
        MarketParams calldata marketParams,
        address controller,
        bool enableSettlement
    ) external;

    function setFee(MarketParams calldata marketParams, uint256 newFee) external;

    function setMarketSupplyCap(bytes32 marketId, uint256 cap) external;

    function unfreezeMarket(bytes32 marketId) external;

    function setMarketCollateralActivationConfig(
        bytes32 marketId,
        CollateralActivationConfig calldata config
    ) external;

    function setMarketSettlementConfig(bytes32 marketId, SettlementConfig calldata config) external;

    function setInstantActivation(bytes32 marketId, address caller, bool enabled) external;

    function addGuardian(bytes32 marketId, address guardian) external;

    function replaceGuardian(bytes32 marketId, address oldGuardian, address newGuardian) external;

    function removeGuardian(bytes32 marketId, address guardian) external;

    function setGuardiansQuorum(bytes32 marketId, uint256 quorum) external;

    function setGuardiansSuspectWindow(bytes32 marketId, uint256 suspectWindow) external;

    function unbanGuardianSignals(bytes32[] calldata marketIds, address account) external;
}

interface ILidoLendMarketController {
    function PAUSER_ROLE() external view returns (bytes32);

    function FREEZER_ROLE() external view returns (bytes32);

    function marketId() external view returns (bytes32);

    function guardianSignals() external view returns (address);

    function supplyCap() external view returns (uint256);

    function hasInstantActivation(address caller) external view returns (bool);

    function collateralActivationConfig() external view returns (CollateralActivationConfig memory);

    function settlementConfig() external view returns (SettlementConfig memory);

    function isFrozen() external view returns (bool);

    function isPaused() external view returns (bool);

    function freeze() external;

    function pauseFor(uint256 duration) external;
}

interface IGuardianSignals {
    function ACCESS_LIMITER_ROLE() external view returns (bytes32);

    function MANAGER_ROLE() external view returns (bytes32);

    function MAX_SUSPECT_WINDOW() external view returns (uint256);

    function isGuardian(address account) external view returns (bool);

    function getGuardianCount() external view returns (uint256);

    function getQuorum() external view returns (uint256);

    function getSuspectWindow() external view returns (uint256);

    function isBanned(bytes32 marketId, address account) external view returns (bool);

    function addGuardian(address guardian) external;

    function ban(bytes32 marketId, address account) external;
}

interface IIrmRouter {
    function marketIrm(bytes32 marketId) external view returns (address);

    function setMarketIrm(MarketParams calldata marketParams, address irm) external;
}

interface IAdaptiveCurveIrm {
    function marketCurveConfig(bytes32 marketId) external view returns (address);

    function applyIrmConfig(MarketParams calldata marketParams, address config) external;
}

/// @notice An immutable curve config the AdaptiveCurveIrm reads, `AdaptiveCurveConfigStub` in
///         contracts/test stands in for one
interface IAdaptiveCurveConfig {
    struct AdaptiveCurveParams {
        int256 curveSteepness;
        int256 adjustmentSpeed;
        int256 targetUtilization;
        int256 initialRateAtTarget;
        int256 minRateAtTarget;
        int256 maxRateAtTarget;
        uint256 maxBorrowRate;
    }

    function getCurveParams() external view returns (AdaptiveCurveParams memory);
}

/// @notice The CircuitBreaker shared by every market, administered by the Easy Track executor
interface ICircuitBreaker {
    function MIN_PAUSE_DURATION() external view returns (uint256);

    function MAX_PAUSE_DURATION() external view returns (uint256);

    function MIN_HEARTBEAT_INTERVAL() external view returns (uint256);

    function MAX_HEARTBEAT_INTERVAL() external view returns (uint256);

    function pauseDuration() external view returns (uint256);

    function heartbeatInterval() external view returns (uint256);

    function getPauser(address pausable) external view returns (address);

    function registerPauser(address pausable, address newPauser) external;

    function setPauseDuration(uint256 newPauseDuration) external;

    function setHeartbeatInterval(uint256 newHeartbeatInterval) external;
}

interface IRiskStewardDashboard {
    function addMarketSteward(bytes32 marketId, address steward) external;

    function removeMarketSteward(bytes32 marketId, address steward) external;

    function isMarketSteward(bytes32 marketId, address steward) external view returns (bool);

    function marketStewards(bytes32 marketId) external view returns (address[] memory);
}

interface IMorphoExitBook {
    function isMarketAllowed(bytes32 marketId) external view returns (bool);

    function setMarketAllowed(MarketParams calldata marketParams, bool allowed) external;
}

interface IErc4626ExitBook {
    function isVaultAllowed(address vault) external view returns (bool);

    function setVaultAllowed(address vault, bool allowed) external;
}

/// @notice The permissionless factory of a market's inert components: its controller and its
///         ERC-4626 wrapper
interface ILidoLendMarketFactory {
    struct MarketSpec {
        address loanToken;
        address collateralToken;
        address oracle;
        uint256 lltv;
        address guardianSignals;
        uint256 supplyCap;
        CollateralActivationConfig activationConfig;
        SettlementConfig settlementConfig;
    }

    struct ERC4626WrapperSpec {
        string name;
        string symbol;
    }

    function deployMarketComponents(
        MarketSpec calldata market,
        ERC4626WrapperSpec calldata wrapperSpec
    ) external returns (bytes32 marketId, address controller, address erc4626Wrapper);
}

interface ILidoLendERC4626 {
    function marketId() external view returns (bytes32);

    function totalSupply() external view returns (uint256);

    function balanceOf(address account) external view returns (uint256);
}

interface ILidoLendPreseeder {
    function PRESEED_RECIPIENT() external view returns (address);

    function previewPreseed(address vault)
        external
        view
        returns (uint256 marketSupplyAssets, uint256 vaultAssets);

    function preseedMarket(MarketParams calldata marketParams, address vault) external;

    function recoverERC20(address token, address recipient, uint256 amount) external;
}
