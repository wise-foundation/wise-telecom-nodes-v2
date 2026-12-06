// SPDX-License-Identifier: -- WISE --

pragma solidity =0.8.36;

import {ReferralRegistryV2FacetBase} from "./ReferralRegistryV2FacetBase.sol";

import {Client} from "@chainlink/contracts-ccip/contracts/libraries/Client.sol";

/**
 * @dev ReferralRegistryV2PayoutFacet: the payout designation lanes of
 * the registry diamond. A referrer designates its payout address under
 * a strictly newer stamp, and anyone pays to push a designation to the
 * hub over CCIP.
 */
contract ReferralRegistryV2PayoutFacet is ReferralRegistryV2FacetBase {

    function setPayoutAddress(
        address _payout
    )
        external
        onlyDelegateCall
        whenImportClosed
    {
        require(
            everAllowedVault[msg.sender] == false,
            InvalidPayoutOwner()
        );

        uint256 stamp = _localSyncKey();

        require(
            stamp > payoutStamp[msg.sender],
            PayoutStampNotNewer()
        );

        payoutAddress[msg.sender] = _payout;

        payoutStamp[msg.sender] = stamp;

        emit PayoutAddressSet(
            msg.sender,
            _payout,
            stamp
        );
    }

    function pushPayoutAddress(
        address _owner
    )
        external
        payable
        onlyDelegateCall
        whenImportClosed
    {
        (
            uint256 stamp,
            address hub,
            address router
        ) = _payoutPushPrelude(
            _owner
        );

        uint64 destChainSelector = payoutHubChainSelector;

        address payout = payoutAddress[_owner];

        Client.EVM2AnyMessage memory message = _payoutPushMessage(
            hub,
            _owner,
            stamp
        );

        uint256 fee = _routerFee(
            router,
            destChainSelector,
            message
        );

        require(
            msg.value >= fee,
            InsufficientPushFee()
        );

        bytes32 messageId = _routerSend(
            router,
            destChainSelector,
            message,
            fee
        );

        emit PayoutPushed(
            _owner,
            destChainSelector,
            payout,
            stamp,
            messageId
        );

        _refundExcess(
            fee,
            true
        );
    }

    function quotePushPayoutFee(
        address _owner
    )
        external
        view
        returns (uint256)
    {
        (
            uint256 stamp,
            address hub,
            address router
        ) = _payoutPushPrelude(
            _owner
        );

        return _routerFee(
            router,
            payoutHubChainSelector,
            _payoutPushMessage(
                hub,
                _owner,
                stamp
            )
        );
    }
}
