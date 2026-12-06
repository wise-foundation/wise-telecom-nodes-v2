// SPDX-License-Identifier: UNLICENSED

pragma solidity =0.8.36;

import {Client} from "@chainlink/contracts-ccip/contracts/libraries/Client.sol";

/**
 * @dev The whole callable surface of the registry diamond in one test
 * handle: the entry contract's own functions and every routed facet
 * function, as the compiled interfaces list them.
 */
interface IReferralRegistryV2Surface {

    function LOCAL_CHAIN_RANK()
        external
        view
        returns (uint256);

    function PREVIOUS_REGISTRY()
        external
        view
        returns (address);

    function allowedVault(
        address _arg0
    )
        external
        view
        returns (bool);

    function allowedVaultQueuedAt(
        address _arg0
    )
        external
        view
        returns (uint256);

    function assignReferrer(
        address _user,
        address _referrer
    )
        external;

    function broadcastSync(
        address _user,
        uint64[] calldata _selectors
    )
        external
        payable;

    function cancelAllowedVaultChange(
        address _vault
    )
        external;

    function cancelCcipRouterChange()
        external;

    function cancelCorrectReferrer(
        address _user
    )
        external;

    function cancelPayoutHubChange()
        external;

    function cancelSelectorProposal(
        bytes4 _selector
    )
        external;

    function cancelSyncPeerChange(
        uint64 _chainSelector
    )
        external;

    function ccipReceive(
        Client.Any2EVMMessage calldata _message
    )
        external;

    function ccipRouter()
        external
        view
        returns (address);

    function ccipRouterChangeQueuedAt()
        external
        view
        returns (uint256);

    function claimOwnership()
        external;

    function consumeCarry(
        address _srcVault,
        address _user
    )
        external
        returns (
            uint256 stagedAt,
            uint256[] memory payload
        );

    function correctionQueuedAt(
        address _arg0
    )
        external
        view
        returns (uint256);

    function correctionsLatched()
        external
        view
        returns (bool);

    function effectiveReferrerOf(
        address _user,
        address _vault
    )
        external
        view
        returns (address);

    function everAllowedVault(
        address _arg0
    )
        external
        view
        returns (bool);

    function executeAllowedVaultChange(
        address _vault
    )
        external;

    function executeCcipRouterChange()
        external;

    function executeCorrectReferrer(
        address _user
    )
        external;

    function executePayoutHubChange()
        external;

    function executeSelectorChanges(
        bytes4[] calldata _selectors
    )
        external;

    function executeSyncPeerChange(
        uint64 _chainSelector
    )
        external;

    function finalizeSyncSetup()
        external;

    function getCarry(
        address _srcVault,
        address _dstVault,
        address _user
    )
        external
        view
        returns (
            uint256 stagedAt,
            uint256[] memory payload
        );

    function getPayoutDesignation(
        address _owner
    )
        external
        view
        returns (
            address payout,
            uint256 stamp
        );

    function getReferrerPair(
        address _user
    )
        external
        view
        returns (
            address referrer,
            uint256 assignedAt,
            uint256 rank
        );

    function importRecords(
        address[] calldata _users
    )
        external;

    function latchCorrections()
        external;

    function latchSeeds()
        external;

    function master()
        external
        view
        returns (address);

    function maxSyncRank()
        external
        view
        returns (uint256);

    function mergeReferrer(
        address _user,
        address _referrer,
        uint256 _assignedAt,
        uint256 _rank
    )
        external;

    function payoutAddress(
        address _arg0
    )
        external
        view
        returns (address);

    function payoutHub()
        external
        view
        returns (address);

    function payoutHubChainSelector()
        external
        view
        returns (uint64);

    function payoutHubChangeQueuedAt()
        external
        view
        returns (uint256);

    function payoutStamp(
        address _arg0
    )
        external
        view
        returns (uint256);

    function pendingFlip(
        address _arg0,
        address _arg1
    )
        external
        view
        returns (address);

    function pokeMigration(
        address _user
    )
        external;

    function pokeMigrationAt(
        address _user,
        address _vault
    )
        external;

    function processedSyncMessageId(
        bytes32 _arg0
    )
        external
        view
        returns (bool);

    function proposeAllowedVault(
        address _vault
    )
        external;

    function proposeCcipRouter(
        address _router
    )
        external;

    function proposeCorrectReferrer(
        address _user,
        address _newReferrer
    )
        external;

    function proposeOwner(
        address _proposedOwner
    )
        external;

    function proposePayoutHub(
        address _hub,
        uint64 _chainSelector
    )
        external;

    function proposeSelectors(
        bytes4[] calldata _selectors,
        address _facet
    )
        external;

    function proposeSyncPeer(
        uint64 _chainSelector,
        address _peer
    )
        external;

    function proposedCcipRouter()
        external
        view
        returns (address);

    function proposedCorrection(
        address _arg0
    )
        external
        view
        returns (address);

    function proposedCorrectionKey(
        address _arg0
    )
        external
        view
        returns (uint256);

    function proposedMaster()
        external
        view
        returns (address);

    function proposedPayoutHub()
        external
        view
        returns (address);

    function proposedPayoutHubChainSelector()
        external
        view
        returns (uint64);

    function proposedSelectorFacet(
        bytes4 _arg0
    )
        external
        view
        returns (address);

    function proposedSyncPeer(
        uint64 _arg0
    )
        external
        view
        returns (address);

    function pushPayoutAddress(
        address _owner
    )
        external
        payable;

    function quotePushPayoutFee(
        address _owner
    )
        external
        view
        returns (uint256);

    function quoteSyncFee(
        address _user,
        uint64[] calldata _selectors
    )
        external
        view
        returns (uint256);

    function raiseMaxSyncRank(
        uint256 _rank
    )
        external;

    function referrerKey(
        address _arg0
    )
        external
        view
        returns (uint256);

    function referrerOf(
        address _arg0
    )
        external
        view
        returns (address);

    function removeSyncPeer(
        uint64 _chainSelector
    )
        external;

    function renounceOwnership()
        external;

    function seedsLatched()
        external
        view
        returns (bool);

    function selectorChangeQueuedAt(
        bytes4 _arg0
    )
        external
        view
        returns (uint256);

    function selectorToFacet(
        bytes4 _arg0
    )
        external
        view
        returns (address);

    function setAllowedVault(
        address _vault,
        bool _allowed
    )
        external;

    function setCcipRouter(
        address _router
    )
        external;

    function setPayoutAddress(
        address _payout
    )
        external;

    function setSyncGasLimit(
        uint64 _gasLimit
    )
        external;

    function setupFinalizedAt()
        external
        view
        returns (uint256);

    function stageCarry(
        address _dstVault,
        address _user,
        uint256[] calldata _payload
    )
        external;

    function supportsInterface(
        bytes4 _interfaceId
    )
        external
        pure
        returns (bool);

    function syncGasLimit()
        external
        view
        returns (uint64);

    function syncInitialized()
        external
        view
        returns (bool);

    function syncPeer(
        uint64 _arg0
    )
        external
        view
        returns (address);

    function syncPeerChangeQueuedAt(
        uint64 _arg0
    )
        external
        view
        returns (uint256);

    function syncPeerEnabled(
        uint64 _arg0
    )
        external
        view
        returns (bool);

    function syncPeerQuarantined(
        uint64 _arg0
    )
        external
        view
        returns (bool);

    function trackedVaultCount()
        external
        view
        returns (uint256);
}
