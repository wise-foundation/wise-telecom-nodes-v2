// SPDX-License-Identifier: -- WISE --

pragma solidity =0.8.36;

import {ReferralRegistryV2FacetBase} from "./ReferralRegistryV2FacetBase.sol";

/**
 * @dev ReferralRegistryV2CorrectionFacet: the dual consent correction
 * lane of the registry diamond. Master proposes a referrer for a user,
 * the user may cancel for three days, and the execute mints a mirrored
 * key that wins every later merge and marks the flip of the old book.
 * `latchCorrections` closes the lane for good.
 */
contract ReferralRegistryV2CorrectionFacet is ReferralRegistryV2FacetBase {

    function proposeCorrectReferrer(
        address _user,
        address _newReferrer
    )
        external
        onlyDelegateCall
        onlyMaster
        whenImportClosed
    {
        require(
            correctionsLatched == false,
            CorrectionsDisabled()
        );

        require(
            _newReferrer != ZERO_ADDRESS,
            ZeroAddress()
        );

        require(
            _newReferrer != _user,
            SelfReferral()
        );

        _requireReferrerIdentity(
            _newReferrer
        );

        _requireNoReferralCycle(
            _user,
            _newReferrer
        );

        address current = referrerOf[_user];

        require(
            _newReferrer != current,
            NothingToCorrect()
        );

        require(
            current == ZERO_ADDRESS
                || (referrerKey[_user] & KEY_RANK_MASK) == LOCAL_CHAIN_RANK,
            WrongCorrectionChain()
        );

        proposedCorrection[_user] = _newReferrer;

        correctionQueuedAt[_user] = block.timestamp;

        proposedCorrectionKey[_user] = referrerKey[_user];

        emit ReferralCorrectionProposed(
            _user,
            current,
            _newReferrer,
            block.timestamp
        );
    }

    function cancelCorrectReferrer(
        address _user
    )
        external
        onlyDelegateCall
    {
        require(
            msg.sender == _user || msg.sender == master,
            NotCorrectionParty()
        );

        require(
            correctionQueuedAt[_user] > 0,
            NoCorrectionProposed()
        );

        _dropCorrectionProposal(
            _user,
            msg.sender
        );
    }

    function executeCorrectReferrer(
        address _user
    )
        external
        onlyDelegateCall
        onlyMaster
    {
        require(
            correctionsLatched == false,
            CorrectionsDisabled()
        );

        uint256 queuedAt = correctionQueuedAt[_user];

        require(
            queuedAt > 0,
            NoCorrectionProposed()
        );

        require(
            block.timestamp >= queuedAt + REFERRER_CORRECTION_DELAY,
            CorrectionTimelockNotElapsed()
        );

        address newReferrer = proposedCorrection[_user];

        _requireReferrerIdentity(
            newReferrer
        );

        _requireNoReferralCycle(
            _user,
            newReferrer
        );

        uint256 currentKey = referrerKey[_user];

        require(
            currentKey == proposedCorrectionKey[_user],
            NothingToCorrect()
        );

        uint256 correctedKey = block.timestamp < SYNC_KEY_MIRROR
            ? _packSyncKey(
                SYNC_KEY_MIRROR - block.timestamp,
                LOCAL_CHAIN_RANK
            )
            : 0;

        require(
            correctedKey != 0
                && (currentKey == 0 || correctedKey < currentKey),
            CorrectionKeyNotLower()
        );

        address oldReferrer = referrerOf[_user];

        delete proposedCorrection[_user];

        delete correctionQueuedAt[_user];

        delete proposedCorrectionKey[_user];

        referrerOf[_user] = newReferrer;

        referrerKey[_user] = correctedKey;

        if (oldReferrer != ZERO_ADDRESS) {
            _markPendingFlips(
                _user,
                oldReferrer
            );
        }

        emit ReferralCorrectionExecuted(
            _user,
            oldReferrer,
            newReferrer,
            correctedKey
        );
    }

    function latchCorrections()
        external
        onlyDelegateCall
        onlyMaster
    {
        require(
            correctionsLatched == false,
            CorrectionsAlreadyLatched()
        );

        correctionsLatched = true;

        emit CorrectionsLatched();
    }
}
