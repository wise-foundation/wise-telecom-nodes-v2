// SPDX-License-Identifier: -- WISE --

pragma solidity =0.8.36;

import {ReferralRegistryV2FacetBase} from "./ReferralRegistryV2FacetBase.sol";

import {Client} from "@chainlink/contracts-ccip/contracts/libraries/Client.sol";
import {IAny2EVMMessageReceiver} from "@chainlink/contracts-ccip/contracts/interfaces/IAny2EVMMessageReceiver.sol";

/**
 * @dev ReferralRegistryV2SyncFacet: the cross-chain sync lanes of the
 * registry diamond. `ccipReceive` accepts a pair from an enabled peer
 * registry once per message and merges it; `broadcastSync` sends a
 * user's current pair and key to the listed peers at the caller's cost.
 * The receive reverts while the import is open.
 */
contract ReferralRegistryV2SyncFacet is ReferralRegistryV2FacetBase, IAny2EVMMessageReceiver {

    function ccipReceive(
        Client.Any2EVMMessage calldata _message
    )
        external
        onlyDelegateCall
        whenImportClosed
    {
        require(
            msg.sender == ccipRouter,
            NotCcipRouter()
        );

        uint64 srcChainSelector = _message.sourceChainSelector;

        address srcPeer = abi.decode(
            _message.sender,
            (address)
        );

        require(
            syncPeerEnabled[srcChainSelector] == true,
            SyncPeerNotEnabled()
        );

        require(
            syncPeer[srcChainSelector] == srcPeer,
            SyncPeerMismatch()
        );

        require(
            processedSyncMessageId[_message.messageId] == false,
            SyncAlreadyProcessed()
        );

        processedSyncMessageId[_message.messageId] = true;

        require(
            _message.data.length == SYNC_PAYLOAD_LENGTH,
            SyncPayloadInvalid()
        );

        (
            uint256 version,
            address user,
            address referrer,
            uint256 assignedAt,
            uint256 rank
        ) = abi.decode(
            _message.data,
            (
                uint256,
                address,
                address,
                uint256,
                uint256
            )
        );

        require(
            version == SYNC_VERSION,
            SyncPayloadInvalid()
        );

        _mergeReferrerPair(
            user,
            referrer,
            assignedAt,
            rank
        );

        emit SyncReceived(
            srcChainSelector,
            _message.messageId,
            user
        );
    }

    function broadcastSync(
        address _user,
        uint64[] calldata _selectors
    )
        external
        payable
        onlyDelegateCall
        whenImportClosed
    {
        (
            uint256 key,
            address router,
            address referrer
        ) = _syncLanePrelude(
            _user,
            _selectors
        );

        uint256 spentFee;

        for (uint256 i; i < _selectors.length; ++i) {

            uint64 selector = _selectors[i];

            Client.EVM2AnyMessage memory message = _syncLaneMessage(
                selector,
                _user,
                referrer,
                key
            );

            uint256 fee = _routerFee(
                router,
                selector,
                message
            );

            spentFee += fee;

            require(
                msg.value >= spentFee,
                InsufficientSyncFee()
            );

            bytes32 messageId = _routerSend(
                router,
                selector,
                message,
                fee
            );

            emit SyncBroadcast(
                _user,
                selector,
                referrer,
                key,
                messageId
            );
        }

        _refundExcess(
            spentFee,
            false
        );
    }

    function quoteSyncFee(
        address _user,
        uint64[] calldata _selectors
    )
        external
        view
        returns (uint256 totalFee)
    {
        (
            uint256 key,
            address router,
            address referrer
        ) = _syncLanePrelude(
            _user,
            _selectors
        );

        for (uint256 i; i < _selectors.length; ++i) {
            totalFee += _routerFee(
                router,
                _selectors[i],
                _syncLaneMessage(
                    _selectors[i],
                    _user,
                    referrer,
                    key
                )
            );
        }
    }
}
