// SPDX-License-Identifier: -- WISE --

pragma solidity =0.8.36;

import {ReferralRegistryV2} from "../../src/registry/pending/ReferralRegistryV2.sol";
import {ReferralRegistryV2RecordFacet} from "../../src/registry/pending/ReferralRegistryV2RecordFacet.sol";
import {ReferralRegistryV2SyncFacet} from "../../src/registry/pending/ReferralRegistryV2SyncFacet.sol";
import {ReferralRegistryV2PayoutFacet} from "../../src/registry/pending/ReferralRegistryV2PayoutFacet.sol";
import {ReferralRegistryV2CorrectionFacet} from "../../src/registry/pending/ReferralRegistryV2CorrectionFacet.sol";
import {ReferralRegistryV2AdminFacet} from "../../src/registry/pending/ReferralRegistryV2AdminFacet.sol";

/// @title ReferralRegistryV2Selectors
/// @notice The facet selector groups of the {ReferralRegistryV2} diamond, in the
/// shape of the vault's and the hub's selector libraries, and the one deploy
/// routine the migration script and the test fixture share. The storage getters,
/// the hook reads (`effectiveReferrerOf`, `getReferrerPair`, `getPayoutDesignation`),
/// `supportsInterface`, the ownership and the selector machinery are native to the
/// entry contract and deliberately absent here. Count: record 8, sync 3, payout 3,
/// correction 4, admin 20, total 38.
library ReferralRegistryV2Selectors {

    function _recordSelectors()
        internal
        pure
        returns (bytes4[] memory selectors)
    {
        selectors = new bytes4[](8);

        selectors[0] = ReferralRegistryV2RecordFacet.assignReferrer.selector;

        selectors[1] = ReferralRegistryV2RecordFacet.mergeReferrer.selector;

        selectors[2] = ReferralRegistryV2RecordFacet.importRecords.selector;

        selectors[3] = ReferralRegistryV2RecordFacet.pokeMigration.selector;

        selectors[4] = ReferralRegistryV2RecordFacet.pokeMigrationAt.selector;

        selectors[5] = ReferralRegistryV2RecordFacet.stageCarry.selector;

        selectors[6] = ReferralRegistryV2RecordFacet.consumeCarry.selector;

        selectors[7] = ReferralRegistryV2RecordFacet.getCarry.selector;
    }

    function _syncSelectors()
        internal
        pure
        returns (bytes4[] memory selectors)
    {
        selectors = new bytes4[](3);

        selectors[0] = ReferralRegistryV2SyncFacet.ccipReceive.selector;

        selectors[1] = ReferralRegistryV2SyncFacet.broadcastSync.selector;

        selectors[2] = ReferralRegistryV2SyncFacet.quoteSyncFee.selector;
    }

    function _payoutSelectors()
        internal
        pure
        returns (bytes4[] memory selectors)
    {
        selectors = new bytes4[](3);

        selectors[0] = ReferralRegistryV2PayoutFacet.setPayoutAddress.selector;

        selectors[1] = ReferralRegistryV2PayoutFacet.pushPayoutAddress.selector;

        selectors[2] = ReferralRegistryV2PayoutFacet.quotePushPayoutFee.selector;
    }

    function _correctionSelectors()
        internal
        pure
        returns (bytes4[] memory selectors)
    {
        selectors = new bytes4[](4);

        selectors[0] = ReferralRegistryV2CorrectionFacet.proposeCorrectReferrer.selector;

        selectors[1] = ReferralRegistryV2CorrectionFacet.cancelCorrectReferrer.selector;

        selectors[2] = ReferralRegistryV2CorrectionFacet.executeCorrectReferrer.selector;

        selectors[3] = ReferralRegistryV2CorrectionFacet.latchCorrections.selector;
    }

    function _adminSelectors()
        internal
        pure
        returns (bytes4[] memory selectors)
    {
        selectors = new bytes4[](20);

        selectors[0] = ReferralRegistryV2AdminFacet.latchSeeds.selector;

        selectors[1] = ReferralRegistryV2AdminFacet.setCcipRouter.selector;

        selectors[2] = ReferralRegistryV2AdminFacet.proposeCcipRouter.selector;

        selectors[3] = ReferralRegistryV2AdminFacet.executeCcipRouterChange.selector;

        selectors[4] = ReferralRegistryV2AdminFacet.cancelCcipRouterChange.selector;

        selectors[5] = ReferralRegistryV2AdminFacet.setSyncGasLimit.selector;

        selectors[6] = ReferralRegistryV2AdminFacet.raiseMaxSyncRank.selector;

        selectors[7] = ReferralRegistryV2AdminFacet.proposeSyncPeer.selector;

        selectors[8] = ReferralRegistryV2AdminFacet.executeSyncPeerChange.selector;

        selectors[9] = ReferralRegistryV2AdminFacet.cancelSyncPeerChange.selector;

        selectors[10] = ReferralRegistryV2AdminFacet.removeSyncPeer.selector;

        selectors[11] = ReferralRegistryV2AdminFacet.finalizeSyncSetup.selector;

        selectors[12] = ReferralRegistryV2AdminFacet.proposePayoutHub.selector;

        selectors[13] = ReferralRegistryV2AdminFacet.executePayoutHubChange.selector;

        selectors[14] = ReferralRegistryV2AdminFacet.cancelPayoutHubChange.selector;

        selectors[15] = ReferralRegistryV2AdminFacet.setAllowedVault.selector;

        selectors[16] = ReferralRegistryV2AdminFacet.proposeAllowedVault.selector;

        selectors[17] = ReferralRegistryV2AdminFacet.executeAllowedVaultChange.selector;

        selectors[18] = ReferralRegistryV2AdminFacet.cancelAllowedVaultChange.selector;

        selectors[19] = ReferralRegistryV2AdminFacet.trackedVaultCount.selector;
    }

    function _deploy(
        address _master,
        uint256 _localChainRank,
        address _previousRegistry
    )
        internal
        returns (ReferralRegistryV2)
    {
        address[] memory facets = new address[](5);

        bytes4[][] memory selectors = new bytes4[][](5);

        facets[0] = address(
            new ReferralRegistryV2RecordFacet()
        );

        selectors[0] = _recordSelectors();

        facets[1] = address(
            new ReferralRegistryV2SyncFacet()
        );

        selectors[1] = _syncSelectors();

        facets[2] = address(
            new ReferralRegistryV2PayoutFacet()
        );

        selectors[2] = _payoutSelectors();

        facets[3] = address(
            new ReferralRegistryV2CorrectionFacet()
        );

        selectors[3] = _correctionSelectors();

        facets[4] = address(
            new ReferralRegistryV2AdminFacet()
        );

        selectors[4] = _adminSelectors();

        return new ReferralRegistryV2(
            _master,
            _localChainRank,
            _previousRegistry,
            facets,
            selectors
        );
    }
}
