// SPDX-FileCopyrightText: 2026 Lido <info@lido.fi>
// SPDX-License-Identifier: GPL-3.0

pragma solidity 0.8.6;

import "../TrustedCaller.sol";
import "../libraries/EVMScriptCreator.sol";
import "../interfaces/IEVMScriptFactory.sol";
import "../interfaces/IRoles.sol";

/// @author TheDZhon, katamarinaki
/// @notice Creates EVMScript that executes a batch of calls through the four Zodiac Roles
/// modifiers of the Lido DAO Active Treasury Management vault. The factory does not restrict
/// what a call does: the modifier rejects any call the role's permissions do not allow.
/// @dev A motion carries the `counter` and, if it changes a modifier's policy, the
/// `policyVersion` it was created at, and reverts at enactment if either has changed.
contract ExecuteTreasuryRoleTransactions is TrustedCaller, IEVMScriptFactory {
    /// @notice A call to `to` with `data`, executed through `modifier_` under `role`.
    /// Always sent with zero value and never as a delegatecall.
    struct Write {
        address modifier_;
        bytes32 role;
        address to;
        bytes data;
    }

    struct Config {
        address trustedCaller;
        address evmScriptExecutor;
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

    event CounterRaised(uint256 counter, address by);
    event PolicyVersionSet(uint256 version);

    // -------------
    // ERRORS
    // -------------

    string private constant ERROR_ZERO_ADDRESS = "ZERO_ADDRESS";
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

    uint256 public constant MAX_WRITES = 64;

    // -------------
    // IMMUTABLES
    // -------------

    /// @notice Address of EVMScriptExecutor, the only caller of `applyMotion`
    address public immutable evmScriptExecutor;
    /// @notice Address of the emergency Safe, which can raise the counter
    address public immutable emergencySafe;
    /// @notice Address of Aragon Voting, which can also raise the counter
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
    uint256 public counter;
    /// @notice Number of enacted motions with a write whose `to` is one of the four modifiers
    uint256 public policyVersion;

    // -------------
    // CONSTRUCTOR
    // -------------

    constructor(Config memory _config) TrustedCaller(_config.trustedCaller) {
        require(_config.evmScriptExecutor != address(0), ERROR_ZERO_ADDRESS);
        require(_config.emergencySafe != address(0), ERROR_ZERO_ADDRESS);
        require(_config.voting != address(0), ERROR_ZERO_ADDRESS);
        require(_config.operatorModifier != address(0), ERROR_ZERO_ADDRESS);
        require(_config.safetyModifier != address(0), ERROR_ZERO_ADDRESS);
        require(_config.ordersModifier != address(0), ERROR_ZERO_ADDRESS);
        require(_config.firstLossModifier != address(0), ERROR_ZERO_ADDRESS);

        require(
            _config.operatorModifier != _config.safetyModifier
                && _config.operatorModifier != _config.ordersModifier
                && _config.operatorModifier != _config.firstLossModifier
                && _config.safetyModifier != _config.ordersModifier
                && _config.safetyModifier != _config.firstLossModifier
                && _config.ordersModifier != _config.firstLossModifier,
            ERROR_DUPLICATE_MODIFIER
        );

        evmScriptExecutor = _config.evmScriptExecutor;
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

    /// @notice Executes the motion's writes in order and reverts if a modifier rejects any of them
    /// @param _evmScriptCallData Encoded as in `createEVMScript`
    function applyMotion(bytes calldata _evmScriptCallData) external {
        require(msg.sender == evmScriptExecutor, ERROR_ONLY_EVM_SCRIPT_EXECUTOR);

        (Write[] memory writes, bool isPolicyWrite) = _validateInputData(_evmScriptCallData);
        if (isPolicyWrite) {
            policyVersion += 1;
            emit PolicyVersionSet(policyVersion);
        }

        for (uint256 i = 0; i < writes.length; i++) {
            Write memory write = writes[i];
            bool success = IRoles(write.modifier_)
                .execTransactionWithRole(write.to, 0, write.data, 0, write.role, true);
            require(success, ERROR_WRITE_FAILED);
        }
    }

    /// @notice Raises the counter. Pending motions can no longer be enacted, but stay listed in
    /// Easy Track until cancelled there.
    function raiseCounter() external {
        require(
            msg.sender == emergencySafe || msg.sender == voting, ERROR_NOT_ALLOWED_TO_RAISE_COUNTER
        );
        counter += 1;
        emit CounterRaised(counter, msg.sender);
    }

    /// @notice Decodes call data used by createEVMScript method
    /// @param _evmScriptCallData Encoded as in `createEVMScript`
    /// @return motionCounter Counter value the motion was created at
    /// @return motionPolicyVersion Policy version the motion was created at
    /// @return writes Writes to execute
    function decodeEVMScriptCallData(bytes calldata _evmScriptCallData)
        external
        pure
        returns (uint256 motionCounter, uint256 motionPolicyVersion, Write[] memory writes)
    {
        return _decodeEVMScriptCallData(_evmScriptCallData);
    }

    /// @notice Returns the permissions to pass to `addEVMScriptFactory` when registering this
    /// factory in Easy Track: its own `applyMotion`
    function addressBook() public view returns (bytes memory) {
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
        returns (Write[] memory writes, bool isPolicyWrite)
    {
        uint256 motionCounter;
        uint256 motionPolicyVersion;
        (motionCounter, motionPolicyVersion, writes) = _decodeEVMScriptCallData(_evmScriptCallData);

        require(motionCounter == counter, ERROR_STALE_COUNTER);
        require(writes.length != 0, ERROR_NO_WRITES);
        require(writes.length <= MAX_WRITES, ERROR_TOO_MANY_WRITES);

        for (uint256 i = 0; i < writes.length; i++) {
            require(_isModifier(writes[i].modifier_), ERROR_UNKNOWN_MODIFIER);
            if (_isModifier(writes[i].to)) isPolicyWrite = true;
        }

        require(!isPolicyWrite || motionPolicyVersion == policyVersion, ERROR_STALE_POLICY_VERSION);
    }

    function _isModifier(address _account) private view returns (bool) {
        return _account == operatorModifier || _account == safetyModifier
            || _account == ordersModifier || _account == firstLossModifier;
    }
}
