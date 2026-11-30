// SPDX-License-Identifier: -- WISE --

pragma solidity =0.8.36;

import {ReferralRegistryDeclarations} from "../ReferralRegistryDeclarations.sol";

/**
 * @dev The storage the successor registry adds behind the unchanged
 * registry layout, shared by the diamond entry contract and every facet:
 * the chain rank and the predecessor (storage, because an immutable of a
 * facet would not be read under DELEGATECALL), the selector routing with
 * its proposal queue, and the instant the setup was finalized. A registry
 * deployed with a zero predecessor has no import and behaves from its
 * first block like a registry whose import is closed. The cycle walk
 * visits at most `CYCLE_WALK_MAX_LINKS` referrers above the named one, so
 * its cost never depends on the length of a referrer chain and a chain
 * longer than the bound is accepted without a further look. A selector
 * change always waits `SELECTOR_CHANGE_DELAY` from its proposal, and a
 * proposal queued before the finalize waits again from the finalize.
 */
abstract contract ReferralRegistryV2Declarations is ReferralRegistryDeclarations {

    uint256 internal constant CYCLE_WALK_MAX_LINKS = 32;

    uint256 internal constant SELECTOR_CHANGE_DELAY = 3 days;

    uint256 public LOCAL_CHAIN_RANK;

    address public PREVIOUS_REGISTRY;

    mapping(bytes4 => address) public selectorToFacet;

    mapping(bytes4 => address) public proposedSelectorFacet;

    mapping(bytes4 => uint256) public selectorChangeQueuedAt;

    uint256 public setupFinalizedAt;

    event ReferralRecordImported(
        address indexed user,
        address indexed referrer,
        uint256 key,
        address payout,
        uint256 payoutStamp
    );

    event SelectorsProposed(
        bytes4[] selectors,
        address indexed facet,
        uint256 executableAt
    );

    event SelectorUpdated(
        bytes4 indexed selector,
        address indexed facet
    );

    event SelectorProposalCancelled(
        bytes4 indexed selector
    );

    error ImportOpen();

    error ImportClosed();

    error FacetWithoutCode();

    error GenesisRoutingMismatch();

    error SelectorAlreadyRouted();
}
