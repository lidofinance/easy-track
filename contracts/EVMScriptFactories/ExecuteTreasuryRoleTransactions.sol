// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.6;

import "../TrustedCaller.sol";
import "../libraries/EVMScriptCreator.sol";
import "../interfaces/IEasyTrack.sol";
import "../interfaces/IEVMScriptFactory.sol";
import "../interfaces/IRoles.sol";

/// @author TheDZhon, katamarinaki
/// @notice Creates EVMScript that executes a batch of role transactions, called writes, through
/// the four Zodiac Roles modifiers of the Lido DAO Active Treasury Management vault. Of a write,
/// the factory checks only that it names one of the four modifiers. The modifier decides whether
/// the role allows the write.
/// @dev A motion carries the `counter` and the `policyVersion` it was created at. The counter
/// always binds, and the policy version binds when a write's `to` is one of the four modifiers.
/// Call data with a stale counter or policy version is rejected at creation and at enactment.
contract ExecuteTreasuryRoleTransactions is TrustedCaller, IEVMScriptFactory {
    /// @notice A write calls `to` with `data` through `modifier_` under `role`. It is always sent
    /// with zero value and never as a delegatecall.
    struct Write {
        address modifier_;
        bytes32 role;
        address to;
        bytes data;
    }

    /// @notice Addresses the factory is deployed with
    struct Config {
        address trustedCaller;
        address easyTrack;
        address emergencySafe;
        address voting;
        address operatorModifier;
        address safetyModifier;
        address ordersModifier;
        address firstLossModifier;
    }

    // -------------
    // EVENTS
    // -------------

    event CounterRaised(uint256 _counter, address indexed _caller);
    event PolicyVersionRaised(uint256 _policyVersion);

    // -------------
    // ERRORS
    // -------------

    string private constant ERROR_ZERO_EASY_TRACK = "ZERO_EASY_TRACK";
    string private constant ERROR_ZERO_EMERGENCY_SAFE = "ZERO_EMERGENCY_SAFE";
    string private constant ERROR_ZERO_VOTING = "ZERO_VOTING";
    string private constant ERROR_ZERO_OPERATOR_MODIFIER = "ZERO_OPERATOR_MODIFIER";
    string private constant ERROR_ZERO_SAFETY_MODIFIER = "ZERO_SAFETY_MODIFIER";
    string private constant ERROR_ZERO_ORDERS_MODIFIER = "ZERO_ORDERS_MODIFIER";
    string private constant ERROR_ZERO_FIRST_LOSS_MODIFIER = "ZERO_FIRST_LOSS_MODIFIER";
    string private constant ERROR_DUPLICATE_MODIFIER = "DUPLICATE_MODIFIER";
    string private constant ERROR_ONLY_EVM_SCRIPT_EXECUTOR = "ONLY_EVM_SCRIPT_EXECUTOR";
    string private constant ERROR_NOT_ALLOWED_TO_RAISE_COUNTER = "NOT_ALLOWED_TO_RAISE_COUNTER";
    string private constant ERROR_STALE_COUNTER = "STALE_COUNTER";
    string private constant ERROR_STALE_POLICY_VERSION = "STALE_POLICY_VERSION";
    string private constant ERROR_NO_WRITES = "NO_WRITES";
    string private constant ERROR_TOO_MANY_WRITES = "TOO_MANY_WRITES";
    string private constant ERROR_UNKNOWN_MODIFIER = "UNKNOWN_MODIFIER";
    string private constant ERROR_WRITE_FAILED = "WRITE_FAILED";

    // -------------
    // CONSTANTS
    // -------------

    /// @notice Largest number of writes one motion may carry. The bound limits the write count
    /// only and does not guarantee that the motion fits the block gas limit at enactment.
    uint256 public constant MAX_WRITES = 64;

    // -------------
    // IMMUTABLES
    // -------------

    /// @notice Address of the Easy Track contract, whose EVMScriptExecutor is the only caller
    /// of `applyMotion`
    IEasyTrack public immutable easyTrack;
    /// @notice Address of the emergency Safe, which can raise the counter
    address public immutable emergencySafe;
    /// @notice Address of the Aragon Voting contract, which can also raise the counter
    address public immutable voting;
    /// @notice Address of the operator Roles modifier
    address public immutable operatorModifier;
    /// @notice Address of the safety Roles modifier
    address public immutable safetyModifier;
    /// @notice Address of the orders Roles modifier
    address public immutable ordersModifier;
    /// @notice Address of the first-loss Roles modifier
    address public immutable firstLossModifier;

    // -------------
    // VARIABLES
    // -------------

    /// @notice Counter that every motion must match
    uint128 public counter;
    /// @notice Number of enacted motions with a write whose `to` is one of the four modifiers
    uint128 public policyVersion;

    // -------------
    // CONSTRUCTOR
    // -------------

    constructor(Config memory _config) TrustedCaller(_config.trustedCaller) {
        require(_config.easyTrack != address(0), ERROR_ZERO_EASY_TRACK);
        require(_config.emergencySafe != address(0), ERROR_ZERO_EMERGENCY_SAFE);
        require(_config.voting != address(0), ERROR_ZERO_VOTING);
        require(_config.operatorModifier != address(0), ERROR_ZERO_OPERATOR_MODIFIER);
        require(_config.safetyModifier != address(0), ERROR_ZERO_SAFETY_MODIFIER);
        require(_config.ordersModifier != address(0), ERROR_ZERO_ORDERS_MODIFIER);
        require(_config.firstLossModifier != address(0), ERROR_ZERO_FIRST_LOSS_MODIFIER);

        require(
            _config.operatorModifier != _config.safetyModifier
                && _config.operatorModifier != _config.ordersModifier
                && _config.operatorModifier != _config.firstLossModifier
                && _config.safetyModifier != _config.ordersModifier
                && _config.safetyModifier != _config.firstLossModifier
                && _config.ordersModifier != _config.firstLossModifier,
            ERROR_DUPLICATE_MODIFIER
        );

        easyTrack = IEasyTrack(_config.easyTrack);
        emergencySafe = _config.emergencySafe;
        voting = _config.voting;
        operatorModifier = _config.operatorModifier;
        safetyModifier = _config.safetyModifier;
        ordersModifier = _config.ordersModifier;
        firstLossModifier = _config.firstLossModifier;
    }

    // -------------
    // EXTERNAL METHODS
    // -------------

    /// @notice Creates EVMScript that calls this factory's `applyMotion` with the motion's calldata
    /// @param _creator Address who creates EVMScript
    /// @param _evmScriptCallData Encoded tuple: (uint256 motionCounter,
    /// uint256 motionPolicyVersion, Write[] writes)
    function createEVMScript(address _creator, bytes calldata _evmScriptCallData)
        external
        view
        override
        onlyTrustedCaller(_creator)
        returns (bytes memory)
    {
        _validateInputData(_evmScriptCallData);

        return EVMScriptCreator.createEVMScript(
            address(this), this.applyMotion.selector, abi.encode(_evmScriptCallData)
        );
    }

    /// @notice Raises `policyVersion` when a write targets a modifier, then executes the motion's
    /// writes in order and reverts if a modifier refuses a write or the call of a write fails
    /// @dev The `WRITE_FAILED` require covers a modifier that returns false on a failed inner
    /// call. A modifier that runs Roles 2.1.1 reverts with `ModuleTransactionFailed` instead, so
    /// the require never fires on it.
    /// @param _evmScriptCallData Encoded as in `createEVMScript`
    function applyMotion(bytes calldata _evmScriptCallData) external {
        require(msg.sender == easyTrack.evmScriptExecutor(), ERROR_ONLY_EVM_SCRIPT_EXECUTOR);

        (Write[] memory writes, bool hasPolicyWrite) = _validateInputData(_evmScriptCallData);
        if (hasPolicyWrite) emit PolicyVersionRaised(++policyVersion);

        for (uint256 i; i < writes.length; ++i) {
            Write memory write = writes[i];
            bool success = IRoles(write.modifier_)
                .execTransactionWithRole(write.to, 0, write.data, 0, write.role, true);
            require(success, ERROR_WRITE_FAILED);
        }
    }

    /// @notice Raises the counter. Pending motions can no longer be enacted, but stay listed in
    /// the Easy Track contract until cancelled there.
    function raiseCounter() external {
        require(
            msg.sender == emergencySafe || msg.sender == voting, ERROR_NOT_ALLOWED_TO_RAISE_COUNTER
        );

        emit CounterRaised(++counter, msg.sender);
    }

    /// @notice Decodes call data used by createEVMScript method
    /// @param _evmScriptCallData Encoded as in `createEVMScript`
    /// @return motionCounter Counter value the motion was created at
    /// @return motionPolicyVersion Policy version the motion was created at, which binds only
    /// when a write targets a modifier
    /// @return writes Writes to execute
    function decodeEVMScriptCallData(bytes calldata _evmScriptCallData)
        external
        pure
        returns (uint256 motionCounter, uint256 motionPolicyVersion, Write[] memory writes)
    {
        return _decodeEVMScriptCallData(_evmScriptCallData);
    }

    /// @notice Returns the address book of this factory, the packed pair of its own address and
    /// the `applyMotion` selector, which `addEVMScriptFactory` takes when registering the
    /// factory in the Easy Track contract
    function addressBook() external view returns (bytes memory) {
        return abi.encodePacked(address(this), this.applyMotion.selector);
    }

    // ------------------
    // PRIVATE METHODS
    // ------------------

    function _decodeEVMScriptCallData(bytes calldata _evmScriptCallData)
        private
        pure
        returns (uint256 motionCounter, uint256 motionPolicyVersion, Write[] memory writes)
    {
        return abi.decode(_evmScriptCallData, (uint256, uint256, Write[]));
    }

    function _validateInputData(bytes calldata _evmScriptCallData)
        private
        view
        returns (Write[] memory writes, bool hasPolicyWrite)
    {
        uint256 motionCounter;
        uint256 motionPolicyVersion;
        (motionCounter, motionPolicyVersion, writes) = _decodeEVMScriptCallData(_evmScriptCallData);

        require(writes.length != 0, ERROR_NO_WRITES);
        require(writes.length <= MAX_WRITES, ERROR_TOO_MANY_WRITES);
        require(motionCounter == counter, ERROR_STALE_COUNTER);

        for (uint256 i; i < writes.length; ++i) {
            Write memory write = writes[i];
            require(_isModifier(write.modifier_), ERROR_UNKNOWN_MODIFIER);

            if (_isModifier(write.to)) hasPolicyWrite = true;
        }

        require(!hasPolicyWrite || motionPolicyVersion == policyVersion, ERROR_STALE_POLICY_VERSION);
    }

    function _isModifier(address _account) private view returns (bool) {
        return _account == operatorModifier || _account == safetyModifier
            || _account == ordersModifier || _account == firstLossModifier;
    }
}
