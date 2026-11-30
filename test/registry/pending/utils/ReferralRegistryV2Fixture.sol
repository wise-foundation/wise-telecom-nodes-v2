// SPDX-License-Identifier: UNLICENSED

pragma solidity =0.8.36;

import {IReferralRegistryV2Surface} from "./IReferralRegistryV2Surface.sol";
import {ReferralRegistryV2Selectors} from "../../../../script/registry/ReferralRegistryV2Selectors.sol";

/**
 * @dev Deploys the registry diamond through the same routine the
 * migration script uses and hands back the one handle the suites call.
 */
library ReferralRegistryV2Fixture {

    function _deploy(
        address _master,
        uint256 _localChainRank,
        address _previousRegistry
    )
        internal
        returns (IReferralRegistryV2Surface)
    {
        return IReferralRegistryV2Surface(
            address(
                ReferralRegistryV2Selectors._deploy(
                    _master,
                    _localChainRank,
                    _previousRegistry
                )
            )
        );
    }
}
