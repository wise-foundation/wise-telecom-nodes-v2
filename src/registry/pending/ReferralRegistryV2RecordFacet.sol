// SPDX-License-Identifier: -- WISE --

pragma solidity =0.8.36;

import {ReferralRegistryV2FacetBase} from "./ReferralRegistryV2FacetBase.sol";
import {IReferralRegistrySource} from "./IReferralRegistrySource.sol";
import {CohortWeeks} from "../../diamond/shared/CohortWeeks.sol";

/**
 * @dev ReferralRegistryV2RecordFacet: the record lanes of the registry
 * diamond. An allowed vault assigns a user's referrer once and merges a
 * carried pair; `importRecords` copies a listed user's referrer, sync
 * key, payout designation and flip markers straight out of the
 * predecessor's storage. It mirrors the predecessor exactly, can be
 * repeated by anyone and is open only until `finalizeSyncSetup`;
 * after the finalize no path copies a record, so nothing this registry
 * decides can be overwritten by the predecessor's older state. The
 * pokes deliver a marked flip to its vault and wait for the finalize
 * like every other record lane; the same-chain carry mailbox is keyed
 * by the staging vault. Assign, merge, stage and consume make no
 * external call.
 */
contract ReferralRegistryV2RecordFacet is ReferralRegistryV2FacetBase {

    function assignReferrer(
        address _user,
        address _referrer
    )
        external
        onlyDelegateCall
        onlyAllowedVault
        whenImportClosed
    {
        require(
            _user != ZERO_ADDRESS
                && _referrer != ZERO_ADDRESS,
            ZeroAddress()
        );

        require(
            _referrer != _user,
            SelfReferral()
        );

        if (referrerOf[_user] != ZERO_ADDRESS) {
            return;
        }

        _requireReferrerIdentity(
            _referrer
        );

        _requireNoReferralCycle(
            _user,
            _referrer
        );

        referrerOf[_user] = _referrer;

        referrerKey[_user] = _localSyncKey();

        emit ReferralAssigned(
            _user,
            _referrer,
            msg.sender
        );
    }

    function mergeReferrer(
        address _user,
        address _referrer,
        uint256 _assignedAt,
        uint256 _rank
    )
        external
        onlyDelegateCall
        onlyAllowedVault
        whenImportClosed
    {
        _mergeReferrerPair(
            _user,
            _referrer,
            _assignedAt,
            _rank
        );
    }

    function importRecords(
        address[] calldata _users
    )
        external
        onlyDelegateCall
    {
        require(
            _importOpen(),
            ImportClosed()
        );

        uint256 count = _users.length;

        for (uint256 i; i < count; ++i) {
            _importRecord(
                _users[i]
            );
        }
    }

    function _importRecord(
        address _user
    )
        private
    {
        IReferralRegistrySource previous = IReferralRegistrySource(
            PREVIOUS_REGISTRY
        );

        address referrer = previous.referrerOf(
            _user
        );

        uint256 key = previous.referrerKey(
            _user
        );

        (
            address payout,
            uint256 stamp
        ) = previous.getPayoutDesignation(
            _user
        );

        bool changed = _importFlipMarkers(
            previous,
            _user
        );

        if (
            referrerOf[_user] != referrer
                || referrerKey[_user] != key
        ) {

            referrerOf[_user] = referrer;

            referrerKey[_user] = key;

            changed = true;
        }

        if (
            payoutAddress[_user] != payout
                || payoutStamp[_user] != stamp
        ) {

            payoutAddress[_user] = payout;

            payoutStamp[_user] = stamp;

            changed = true;
        }

        if (changed == false) {
            return;
        }

        emit ReferralRecordImported(
            _user,
            referrer,
            key,
            payout,
            stamp
        );
    }

    function _importFlipMarkers(
        IReferralRegistrySource _previous,
        address _user
    )
        private
        returns (bool changed)
    {
        uint256 count = trackedVaults.length;

        for (uint256 i; i < count; ++i) {

            address vault = trackedVaults[i];

            address marker = _previous.pendingFlip(
                vault,
                _user
            );

            address local = pendingFlip[vault][_user];

            if (marker == local) {
                continue;
            }

            pendingFlip[vault][_user] = marker;

            changed = true;

            if (marker == ZERO_ADDRESS) {

                emit FlipCleared(
                    vault,
                    _user,
                    local
                );

                continue;
            }

            emit FlipMarked(
                vault,
                _user,
                marker
            );
        }
    }

    function pokeMigration(
        address _user
    )
        external
        onlyDelegateCall
        whenImportClosed
    {
        uint256 count = trackedVaults.length;

        for (uint256 i; i < count; ++i) {

            _pokeVault(
                trackedVaults[i],
                _user
            );
        }
    }

    function pokeMigrationAt(
        address _user,
        address _vault
    )
        external
        onlyDelegateCall
        whenImportClosed
    {
        _pokeVault(
            _vault,
            _user
        );
    }

    function stageCarry(
        address _dstVault,
        address _user,
        uint256[] calldata _payload
    )
        external
        onlyDelegateCall
        onlyAllowedVault
    {
        require(
            _dstVault != ZERO_ADDRESS
                && _user != ZERO_ADDRESS,
            ZeroAddress()
        );

        require(
            _dstVault != msg.sender
                && _payload.length > 0
                && _payload.length <= CohortWeeks.MAX_CARRY_WORDS,
            CarryPayloadInvalid()
        );

        carryPayload[msg.sender][_dstVault][_user] = _payload;

        carryStagedAt[msg.sender][_dstVault][_user] = block.timestamp;

        emit CarryStaged(
            msg.sender,
            _dstVault,
            _user,
            _payload.length
        );
    }

    function consumeCarry(
        address _srcVault,
        address _user
    )
        external
        onlyDelegateCall
        onlyAllowedVault
        returns (
            uint256 stagedAt,
            uint256[] memory payload
        )
    {
        stagedAt = carryStagedAt[_srcVault][msg.sender][_user];

        if (stagedAt == 0) {
            return (
                0,
                payload
            );
        }

        payload = carryPayload[_srcVault][msg.sender][_user];

        delete carryPayload[_srcVault][msg.sender][_user];

        delete carryStagedAt[_srcVault][msg.sender][_user];

        emit CarryConsumed(
            _srcVault,
            msg.sender,
            _user,
            stagedAt
        );
    }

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
        )
    {
        stagedAt = carryStagedAt[_srcVault][_dstVault][_user];

        payload = carryPayload[_srcVault][_dstVault][_user];
    }
}
