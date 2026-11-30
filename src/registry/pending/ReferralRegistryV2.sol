// SPDX-License-Identifier: -- WISE --

pragma solidity =0.8.36;

import {ReferralRegistryV2Declarations} from "./ReferralRegistryV2Declarations.sol";
import {IReferralRegistrySource} from "./IReferralRegistrySource.sol";
import {OwnableMaster} from "../../diamond/shared/OwnableMaster.sol";

import {IAny2EVMMessageReceiver} from "@chainlink/contracts-ccip/contracts/interfaces/IAny2EVMMessageReceiver.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";

import {
    FacetNotFound,
    NoSelectorChangeQueued,
    SelectorTimelockNotElapsed
} from "../../diamond/shared/DiamondErrors.sol";

/**
 * @dev ReferralRegistryV2: the write-once referrer registry of one chain
 * as a diamond, the successor of a registry whose cycle walk had no hop
 * bound. This contract holds the storage, the two-step ownership, the
 * selector routing and the fallback dispatcher, and it answers the reads
 * a vault makes inside its transfer hook (`referrerOf`,
 * `effectiveReferrerOf`, `getReferrerPair`, `getPayoutDesignation`, the
 * latches and the quarantine flag) from its own code, so a lookup never
 * depends on a routed facet and never reverts. Every lane that writes a
 * record lives in a facet that shares the declaration layout: the record
 * facet (assign, merge, the import from the predecessor, the flip pokes
 * and the carry mailbox), the sync facet, the payout facet, the
 * correction facet and the admin facet. The constructor routes the
 * genesis selectors, each exactly once, so the registry never exists
 * unrouted, and it takes over every one-way latch its predecessor has
 * already set, so a successor never reads as unlatched while its setup
 * is open (the finalize repeats the takeover for a latch set in
 * between, and a predecessor address without code fails the
 * construction); afterwards a
 * selector changes through propose and execute, always three days after
 * the later of its proposal and the finalize, while the setup is open as
 * well, so no proposal can skip the public wait and one queued during
 * the setup waits again from the finalize. A facet can only be replaced in
 * public: the proposal names the selectors and the new facet for the
 * whole delay and master may cancel it.
 */
contract ReferralRegistryV2 is
    ReferralRegistryV2Declarations,
    IERC165
{

    constructor(
        address _master,
        uint256 _localChainRank,
        address _previousRegistry,
        address[] memory _facets,
        bytes4[][] memory _selectors
    )
        OwnableMaster(
            _master
        )
    {
        require(
            _localChainRank <= MAX_CHAIN_RANK,
            InvalidChainRank()
        );

        require(
            _facets.length == _selectors.length,
            GenesisRoutingMismatch()
        );

        LOCAL_CHAIN_RANK = _localChainRank;

        PREVIOUS_REGISTRY = _previousRegistry;

        if (_previousRegistry != ZERO_ADDRESS) {
            _takeOverLatches(
                _previousRegistry
            );
        }

        maxSyncRank = _localChainRank > DEFAULT_MAX_SYNC_RANK
            ? _localChainRank
            : DEFAULT_MAX_SYNC_RANK;

        emit MaxSyncRankRaised(
            maxSyncRank
        );

        for (uint256 i; i < _facets.length; ++i) {
            _routeGenesis(
                _facets[i],
                _selectors[i]
            );
        }
    }

    function _takeOverLatches(
        address _previousRegistry
    )
        private
    {
        if (IReferralRegistrySource(_previousRegistry).correctionsLatched() == true) {

            correctionsLatched = true;

            emit CorrectionsLatched();
        }

        if (IReferralRegistrySource(_previousRegistry).seedsLatched() == true) {

            seedsLatched = true;

            emit SeedsLatched();
        }
    }

    function _routeGenesis(
        address _facet,
        bytes4[] memory _facetSelectors
    )
        private
    {
        require(
            _facet.code.length > 0,
            FacetWithoutCode()
        );

        for (uint256 i; i < _facetSelectors.length; ++i) {

            require(
                selectorToFacet[_facetSelectors[i]] == ZERO_ADDRESS,
                SelectorAlreadyRouted()
            );

            selectorToFacet[_facetSelectors[i]] = _facet;

            emit SelectorUpdated(
                _facetSelectors[i],
                _facet
            );
        }
    }

    // ---- Hook reads ----

    function getReferrerPair(
        address _user
    )
        external
        view
        returns (
            address referrer,
            uint256 assignedAt,
            uint256 rank
        )
    {
        referrer = referrerOf[_user];

        uint256 key = referrerKey[_user];

        assignedAt = key >> KEY_RANK_SHIFT;

        rank = key & KEY_RANK_MASK;
    }

    function effectiveReferrerOf(
        address _user,
        address _vault
    )
        external
        view
        returns (address)
    {
        address old = pendingFlip[_vault][_user];

        if (old != ZERO_ADDRESS) {
            return old;
        }

        return referrerOf[_user];
    }

    function getPayoutDesignation(
        address _owner
    )
        external
        view
        returns (
            address payout,
            uint256 stamp
        )
    {
        return (
            payoutAddress[_owner],
            payoutStamp[_owner]
        );
    }

    function supportsInterface(
        bytes4 _interfaceId
    )
        external
        pure
        returns (bool)
    {
        return _interfaceId == type(IAny2EVMMessageReceiver).interfaceId
            || _interfaceId == type(IERC165).interfaceId;
    }

    // ---- Selector propose / execute / cancel ----

    function proposeSelectors(
        bytes4[] calldata _selectors,
        address _facet
    )
        external
        onlyMaster
    {
        for (uint256 i; i < _selectors.length; ++i) {

            proposedSelectorFacet[_selectors[i]] = _facet;

            selectorChangeQueuedAt[_selectors[i]] = block.timestamp;
        }

        uint256 executableAt = block.timestamp
            + SELECTOR_CHANGE_DELAY;

        emit SelectorsProposed(
            _selectors,
            _facet,
            executableAt
        );
    }

    function executeSelectorChanges(
        bytes4[] calldata _selectors
    )
        external
        onlyMaster
    {
        for (uint256 i; i < _selectors.length; ++i) {
            _applySelectorChange(
                _selectors[i]
            );
        }
    }

    function _applySelectorChange(
        bytes4 _selector
    )
        private
    {
        uint256 queuedAt = selectorChangeQueuedAt[_selector];

        require(
            queuedAt > 0,
            NoSelectorChangeQueued()
        );

        uint256 finalizedAt = setupFinalizedAt;

        uint256 waitFrom = queuedAt > finalizedAt
            ? queuedAt
            : finalizedAt;

        require(
            block.timestamp >= waitFrom + SELECTOR_CHANGE_DELAY,
            SelectorTimelockNotElapsed()
        );

        address newFacet = proposedSelectorFacet[_selector];

        require(
            newFacet == ZERO_ADDRESS
                || newFacet.code.length > 0,
            FacetWithoutCode()
        );

        selectorToFacet[_selector] = newFacet;

        proposedSelectorFacet[_selector] = ZERO_ADDRESS;

        selectorChangeQueuedAt[_selector] = 0;

        emit SelectorUpdated(
            _selector,
            newFacet
        );
    }

    function cancelSelectorProposal(
        bytes4 _selector
    )
        external
        onlyMaster
    {
        require(
            selectorChangeQueuedAt[_selector] > 0,
            NoSelectorChangeQueued()
        );

        proposedSelectorFacet[_selector] = ZERO_ADDRESS;

        selectorChangeQueuedAt[_selector] = 0;

        emit SelectorProposalCancelled(
            _selector
        );
    }

    // ---- Fallback dispatcher ----

    fallback()
        external
        payable
    {
        address facet = selectorToFacet[msg.sig];

        require(
            facet != ZERO_ADDRESS,
            FacetNotFound()
        );

        assembly {
            calldatacopy(0, 0, calldatasize())
            let result := delegatecall(gas(), facet, 0, calldatasize(), 0, 0)
            returndatacopy(0, 0, returndatasize())
            switch result
            case 0 { revert(0, returndatasize()) }
            default { return(0, returndatasize()) }
        }
    }
}
