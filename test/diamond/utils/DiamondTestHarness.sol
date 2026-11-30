// SPDX-License-Identifier: UNLICENSED

pragma solidity =0.8.36;

import {Test} from "forge-std/Test.sol";

import {WiseTelecomNodesDiamond} from "../../../src/diamond/vault/WiseTelecomNodesDiamond.sol";
import {WiseTelecomNodesInitParams} from "../../../src/diamond/vault/WiseTelecomNodesDiamondStructs.sol";
import {AdminFacet} from "../../../src/diamond/vault/facets/AdminFacet.sol";
import {ProxyFacet} from "../../../src/diamond/vault/facets/ProxyFacet.sol";
import {UserFacet} from "../../../src/diamond/vault/facets/UserFacet.sol";
import {SweepFacet} from "../../../src/diamond/vault/facets/SweepFacet.sol";
import {CashedInterestFacet} from "../../../src/diamond/vault/facets/CashedInterestFacet.sol";
import {BurnWiseFacet} from "../../../src/diamond/vault/facets/BurnWiseFacet.sol";
import {MoveFacet} from "../../../src/diamond/vault/facets/MoveFacet.sol";
import {Permit2UserFacet} from "../../../src/diamond/vault/facets/Permit2UserFacet.sol";
import {MulticallFacet} from "../../../src/diamond/vault/facets/MulticallFacet.sol";
import {QueueAdminFacet} from "../../../src/diamond/vault/facets/QueueAdminFacet.sol";
import {QueueJoinLeaveFacet} from "../../../src/diamond/vault/facets/QueueJoinLeaveFacet.sol";
import {QueueFulfillFacet} from "../../../src/diamond/vault/facets/QueueFulfillFacet.sol";
import {QueueViewFacet} from "../../../src/diamond/vault/facets/QueueViewFacet.sol";

import {ReferralRegistry} from "../../../src/registry/ReferralRegistry.sol";

import {WiseTelecomNodesDiamondSelectors} from "../../../script/diamond/WiseTelecomNodesDiamondSelectors.sol";

/**
 * @dev Shared scaffolding for diamond tests. Owns the deploy +
 * wire + finalize sequence and the per-facet selector wiring so
 * individual test files don't duplicate ~95 lines of boilerplate
 * (and so a new facet only requires updating the harness).
 *
 * Inheritors call `_deployDiamond(_usd)` from their `setUp`. The
 * test contract becomes the master because the diamond
 * constructor records `msg.sender` and the test contract is the
 * one calling `new WiseTelecomNodesDiamond(...)`.
 *
 * Cap is fixed at 1e9 * 1e6 (1 billion units of a 6-decimal
 * token). Every supported underlying on the production chains
 * (USDC, USDT, USDT0) is 6 decimals, so the constant covers
 * every current use case.
 */
abstract contract DiamondTestHarness is Test {

    address internal constant CANONICAL_PERMIT2 = 0x000000000022D473030F116dDEE9F6B43aC78BA3;

    address internal thirdPty = address(0xCAFE);
    address internal worker = address(0xD00D);

    uint256 internal constant TOTAL_DEPOSIT_CAP = 1_000_000_000 * 1e6;
    uint256 internal constant INTEREST_RATE = 2000;
    uint8 internal constant DEFAULT_DECIMALS = 6;

    function _deployDiamond(
        address _usd
    )
        internal
        returns (WiseTelecomNodesDiamond d)
    {
        d = _newDiamond(
            _usd
        );

        _wireAllFacets(
            d
        );

        d.finalizeSetup();
    }

    function _deployDiamondWithQueue(
        address _usd
    )
        internal
        returns (WiseTelecomNodesDiamond d)
    {
        d = _newDiamond(
            _usd
        );

        _wireAllFacets(
            d
        );

        _wireQueueFacets(
            d
        );

        d.finalizeSetup();
    }

    function _newDiamond(
        address _usd
    )
        internal
        returns (WiseTelecomNodesDiamond d)
    {
        _ensurePermit2();

        d = new WiseTelecomNodesDiamond(
            WiseTelecomNodesInitParams({
                usdAddress: _usd,
                thirdPartyAddress: thirdPty,
                workerAddress: worker,
                oldVault: address(0),
                initialDistributionAddresses: new address[](0),
                initialDistributionAmounts: new uint256[](0),
                totalDepositCap: TOTAL_DEPOSIT_CAP,
                interestRate: INTEREST_RATE,
                decimalsValue: DEFAULT_DECIMALS,
                tokenName: "Wise Telecom Nodes",
                tokenSymbol: "WTN"
            })
        );
    }

    function _wireAllFacets(
        WiseTelecomNodesDiamond d
    )
        internal
    {
        _wireOne(
            d,
            address(new AdminFacet()),
            WiseTelecomNodesDiamondSelectors._adminSelectors()
        );

        _wireOne(
            d,
            address(new ProxyFacet()),
            WiseTelecomNodesDiamondSelectors._proxySelectors()
        );

        _wireOne(
            d,
            address(new UserFacet()),
            WiseTelecomNodesDiamondSelectors._userSelectors()
        );

        _wireOne(
            d,
            address(new SweepFacet()),
            WiseTelecomNodesDiamondSelectors._sweepSelectors()
        );

        _wireOne(
            d,
            address(new CashedInterestFacet()),
            WiseTelecomNodesDiamondSelectors._cashedInterestSelectors()
        );

        _wireOne(
            d,
            address(new BurnWiseFacet()),
            WiseTelecomNodesDiamondSelectors._burnWiseSelectors()
        );

        _wireOne(
            d,
            address(new MoveFacet()),
            WiseTelecomNodesDiamondSelectors._moveSelectors()
        );

        _wireOne(
            d,
            address(new Permit2UserFacet()),
            WiseTelecomNodesDiamondSelectors._permit2Selectors()
        );

        _wireOne(
            d,
            address(new MulticallFacet()),
            WiseTelecomNodesDiamondSelectors._multicallSelectors()
        );
    }

    function _wireQueueFacets(
        WiseTelecomNodesDiamond d
    )
        internal
    {
        _wireOne(
            d,
            address(new QueueAdminFacet()),
            WiseTelecomNodesDiamondSelectors._queueAdminSelectors()
        );

        _wireOne(
            d,
            address(new QueueJoinLeaveFacet()),
            WiseTelecomNodesDiamondSelectors._queueJoinLeaveSelectors()
        );

        _wireOne(
            d,
            address(new QueueFulfillFacet()),
            WiseTelecomNodesDiamondSelectors._queueFulfillSelectors()
        );

        _wireOne(
            d,
            address(new QueueViewFacet()),
            WiseTelecomNodesDiamondSelectors._queueViewSelectors()
        );
    }

    function _wireOne(
        WiseTelecomNodesDiamond d,
        address _facet,
        bytes4[] memory _sels
    )
        internal
    {
        d.proposeSelectors(
            _sels,
            _facet
        );

        d.executeSelectorChanges(
            _sels
        );
    }

    /**
     * @dev Deploys a fresh {ReferralRegistry} (the test contract
     * becomes its master), allowlists the diamond as a writer and
     * wires the slot-77 pointer through the {AdminFacet} trio. Must
     * run after `_wireAllFacets` (the trio needs routing) and before
     * `finalizeSetup()` so the pointer timelock is in its instant
     * pre-initialization window, the same seam the hook install
     * uses. Multi-diamond suites use `_wireReferralRegistryShared`
     * directly so all vaults on the simulated chain consult ONE
     * registry, the production topology.
     */
    function _wireReferralRegistry(
        WiseTelecomNodesDiamond d
    )
        internal
        returns (ReferralRegistry registry)
    {
        registry = new ReferralRegistry(
            address(this),
            0
        );

        _wireReferralRegistryShared(
            d,
            registry
        );
    }

    function _wireReferralRegistryShared(
        WiseTelecomNodesDiamond d,
        ReferralRegistry _registry
    )
        internal
    {
        _registry.setAllowedVault(
            address(d),
            true
        );

        AdminFacet(address(d)).proposeReferralRegistry(
            address(_registry)
        );

        AdminFacet(address(d)).executeReferralRegistryChange();
    }

    /**
     * @dev {Permit2UserFacet}'s constructor reverts if no
     * contract is present at the canonical Permit2 address. Tests
     * that don't need real Permit2 behaviour still trigger the
     * check because the harness deploys the full facet set; etch a
     * minimal STOP at the canonical slot so the check passes. Tests
     * needing a real-ish Permit2 (the Permit2 facet test) etch a
     * full mock BEFORE calling `_deployDiamond`; that prior etch
     * is preserved here.
     */
    function _ensurePermit2()
        internal
    {
        if (CANONICAL_PERMIT2.code.length > 0) {
            return;
        }

        vm.etch(
            CANONICAL_PERMIT2,
            hex"00"
        );
    }

    /**
     * @dev Moves shares between two holders without running the
     * transfer hook (a master burn and mint), a way a stake can
     * still leave a holder unseen while the recorder is disarmed.
     */
    function _moveUnseen(
        WiseTelecomNodesDiamond _vault,
        address _from,
        address _to,
        uint256 _amount
    )
        internal
    {
        AdminFacet(address(_vault)).burnSupply(
            _from,
            _amount
        );

        AdminFacet(address(_vault)).mintSupply(
            _to,
            _amount
        );
    }
}
