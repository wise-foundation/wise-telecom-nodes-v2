// SPDX-License-Identifier: -- WISE --

pragma solidity =0.8.36;

/**
 * @dev The read surface of the registry a successor registry imports
 * from: a user's referrer and sync key, the payout designation, the flip
 * marker of one vault and the two one-way latches. Every function is a
 * plain storage read of the predecessor.
 */
interface IReferralRegistrySource {

    function referrerOf(
        address _user
    )
        external
        view
        returns (address);

    function referrerKey(
        address _user
    )
        external
        view
        returns (uint256);

    function getPayoutDesignation(
        address _owner
    )
        external
        view
        returns (
            address payout,
            uint256 stamp
        );

    function pendingFlip(
        address _vault,
        address _user
    )
        external
        view
        returns (address);

    function correctionsLatched()
        external
        view
        returns (bool);

    function seedsLatched()
        external
        view
        returns (bool);
}
