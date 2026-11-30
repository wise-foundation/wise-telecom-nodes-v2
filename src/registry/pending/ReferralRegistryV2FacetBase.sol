// SPDX-License-Identifier: -- WISE --

pragma solidity =0.8.36;

import {ReferralRegistryV2Helper} from "./ReferralRegistryV2Helper.sol";
import {OwnableMaster} from "../../diamond/shared/OwnableMaster.sol";

import {OnlyDelegateCall} from "../../diamond/shared/DiamondErrors.sol";

/**
 * @dev ReferralRegistryV2FacetBase: the delegatecall guard of the routed
 * registry facets; a direct call to a facet address reverts
 * OnlyDelegateCall. A facet holds no state of its own: every write lands
 * in the storage of the registry diamond that routes to it.
 */
abstract contract ReferralRegistryV2FacetBase is ReferralRegistryV2Helper {

    address internal immutable _self;

    constructor()
        OwnableMaster(
            msg.sender
        )
    {
        _self = address(this);
    }

    modifier onlyDelegateCall() {
        require(
            address(this) != _self,
            OnlyDelegateCall()
        );
        _;
    }
}
