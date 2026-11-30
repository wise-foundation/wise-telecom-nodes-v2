// SPDX-License-Identifier: UNLICENSED

pragma solidity =0.8.36;

import {Test} from "forge-std/Test.sol";

import {IReferralRegistryV2Surface} from "./utils/IReferralRegistryV2Surface.sol";
import {ReferralRegistryV2Fixture} from "./utils/ReferralRegistryV2Fixture.sol";
import {ReferralRegistryV2} from "../../../src/registry/pending/ReferralRegistryV2.sol";
import {ReferralRegistryV2Declarations} from "../../../src/registry/pending/ReferralRegistryV2Declarations.sol";
import {ReferralRegistryV2RecordFacet} from "../../../src/registry/pending/ReferralRegistryV2RecordFacet.sol";
import {ReferralRegistryV2Selectors} from "../../../script/registry/ReferralRegistryV2Selectors.sol";
import {NotMaster} from "../../../src/diamond/shared/OwnableMaster.sol";

import {
    FacetNotFound,
    NoSelectorChangeQueued,
    SelectorTimelockNotElapsed,
    OnlyDelegateCall
} from "../../../src/diamond/shared/DiamondErrors.sol";

import {IAny2EVMMessageReceiver} from "@chainlink/contracts-ccip/contracts/interfaces/IAny2EVMMessageReceiver.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";

/**
 * @dev The diamond shell of the successor registry: the constructor
 * routes every genesis selector to its facet and refuses a facet without
 * code or a mismatched table; an unrouted selector and a plain transfer
 * revert; a facet called directly reverts; a selector change waits three
 * days from its proposal, while the setup is open as well, and a proposal
 * queued during the setup waits three days from the finalize; the lane
 * is master only; and the hook reads answer from the entry contract with
 * every facet unrouted.
 */
contract ReferralRegistryV2DiamondTest is Test {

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

    uint256 internal constant BASE_TIME = 3_000 weeks + 1 hours;

    uint256 internal constant SELECTOR_DELAY = 3 days;

    address internal user1 = address(0xA1);

    address internal refA = address(0xB1);

    address internal vaultA = address(0xD1);

    address internal stranger = address(0xC1);

    address internal routerEoa = address(0xE3);

    IReferralRegistryV2Surface internal registry;

    function setUp()
        public
    {
        vm.warp(
            BASE_TIME
        );

        registry = ReferralRegistryV2Fixture._deploy(
            address(this),
            2,
            address(0)
        );

        registry.setAllowedVault(
            vaultA,
            true
        );
    }

    // ---- helpers ----

    function _assignSelector()
        internal
        pure
        returns (bytes4[] memory selectors)
    {
        selectors = new bytes4[](1);

        selectors[0] = ReferralRegistryV2RecordFacet.assignReferrer.selector;
    }

    function _finalize()
        internal
    {
        registry.setCcipRouter(
            routerEoa
        );

        registry.finalizeSyncSetup();
    }

    function _assertGroupRoutes(
        bytes4[] memory _selectors
    )
        internal
        view
        returns (address facet)
    {
        facet = registry.selectorToFacet(
            _selectors[0]
        );

        assertTrue(
            facet != address(0)
        );

        for (uint256 i; i < _selectors.length; ++i) {
            assertEq(
                registry.selectorToFacet(
                    _selectors[i]
                ),
                facet
            );
        }
    }

    // ---- genesis routing ----

    function test_constructor_routesEveryGenesisSelector()
        public
        view
    {
        address record = _assertGroupRoutes(
            ReferralRegistryV2Selectors._recordSelectors()
        );

        address sync = _assertGroupRoutes(
            ReferralRegistryV2Selectors._syncSelectors()
        );

        address payout = _assertGroupRoutes(
            ReferralRegistryV2Selectors._payoutSelectors()
        );

        address correction = _assertGroupRoutes(
            ReferralRegistryV2Selectors._correctionSelectors()
        );

        address admin = _assertGroupRoutes(
            ReferralRegistryV2Selectors._adminSelectors()
        );

        assertTrue(
            record != sync
                && sync != payout
                && payout != correction
                && correction != admin
        );

        assertEq(
            registry.LOCAL_CHAIN_RANK(),
            2
        );

        assertEq(
            registry.PREVIOUS_REGISTRY(),
            address(0)
        );

        assertEq(
            registry.maxSyncRank(),
            3
        );

        assertEq(
            registry.master(),
            address(this)
        );
    }

    function test_RevertWhen_constructor_facetWithoutCode()
        public
    {
        address[] memory facets = new address[](1);

        bytes4[][] memory selectors = new bytes4[][](1);

        facets[0] = stranger;

        selectors[0] = _assignSelector();

        vm.expectRevert(
            ReferralRegistryV2Declarations.FacetWithoutCode.selector
        );

        new ReferralRegistryV2(
            address(this),
            0,
            address(0),
            facets,
            selectors
        );
    }

    function test_RevertWhen_constructor_selectorRoutedTwice()
        public
    {
        address[] memory facets = new address[](2);

        bytes4[][] memory selectors = new bytes4[][](2);

        facets[0] = address(
            new ReferralRegistryV2RecordFacet()
        );

        facets[1] = facets[0];

        selectors[0] = _assignSelector();

        selectors[1] = _assignSelector();

        vm.expectRevert(
            ReferralRegistryV2Declarations.SelectorAlreadyRouted.selector
        );

        new ReferralRegistryV2(
            address(this),
            0,
            address(0),
            facets,
            selectors
        );
    }

    function test_RevertWhen_constructor_predecessorWithoutCode()
        public
    {
        vm.expectRevert();

        new ReferralRegistryV2(
            address(this),
            0,
            stranger,
            new address[](0),
            new bytes4[][](0)
        );
    }

    function test_RevertWhen_constructor_routingTableMismatch()
        public
    {
        vm.expectRevert(
            ReferralRegistryV2Declarations.GenesisRoutingMismatch.selector
        );

        new ReferralRegistryV2(
            address(this),
            0,
            address(0),
            new address[](1),
            new bytes4[][](0)
        );
    }

    // ---- dispatcher ----

    function test_RevertWhen_unroutedSelector()
        public
    {
        (
            bool ok,
            bytes memory returnData
        ) = address(registry).call(
            abi.encodeWithSelector(
                bytes4(0xdeadbeef)
            )
        );

        assertFalse(
            ok
        );

        assertEq(
            bytes4(returnData),
            FacetNotFound.selector
        );
    }

    function test_RevertWhen_plainTransfer()
        public
    {
        vm.deal(
            address(this),
            1 ether
        );

        (
            bool ok,
        ) = address(registry).call{value: 1 ether}(
            ""
        );

        assertFalse(
            ok
        );
    }

    function test_RevertWhen_facetCalledDirectly()
        public
    {
        address facet = registry.selectorToFacet(
            ReferralRegistryV2RecordFacet.assignReferrer.selector
        );

        vm.prank(
            vaultA
        );

        vm.expectRevert(
            OnlyDelegateCall.selector
        );

        ReferralRegistryV2RecordFacet(facet).assignReferrer(
            user1,
            refA
        );
    }

    // ---- selector lane ----

    function test_selectorChange_duringSetup_waitsThreeDays()
        public
    {
        address replacement = address(
            new ReferralRegistryV2RecordFacet()
        );

        address genesisFacet = registry.selectorToFacet(
            ReferralRegistryV2RecordFacet.assignReferrer.selector
        );

        vm.expectEmit(
            true,
            true,
            true,
            true,
            address(registry)
        );

        emit SelectorsProposed(
            _assignSelector(),
            replacement,
            BASE_TIME + SELECTOR_DELAY
        );

        registry.proposeSelectors(
            _assignSelector(),
            replacement
        );

        assertEq(
            registry.proposedSelectorFacet(
                ReferralRegistryV2RecordFacet.assignReferrer.selector
            ),
            replacement
        );

        assertEq(
            registry.selectorChangeQueuedAt(
                ReferralRegistryV2RecordFacet.assignReferrer.selector
            ),
            BASE_TIME
        );

        vm.expectRevert(
            SelectorTimelockNotElapsed.selector
        );

        registry.executeSelectorChanges(
            _assignSelector()
        );

        vm.warp(
            BASE_TIME + SELECTOR_DELAY - 1
        );

        vm.expectRevert(
            SelectorTimelockNotElapsed.selector
        );

        registry.executeSelectorChanges(
            _assignSelector()
        );

        assertEq(
            registry.selectorToFacet(
                ReferralRegistryV2RecordFacet.assignReferrer.selector
            ),
            genesisFacet
        );

        vm.warp(
            BASE_TIME + SELECTOR_DELAY
        );

        assertFalse(
            registry.syncInitialized()
        );

        vm.expectEmit(
            true,
            true,
            true,
            true,
            address(registry)
        );

        emit SelectorUpdated(
            ReferralRegistryV2RecordFacet.assignReferrer.selector,
            replacement
        );

        registry.executeSelectorChanges(
            _assignSelector()
        );

        assertEq(
            registry.selectorToFacet(
                ReferralRegistryV2RecordFacet.assignReferrer.selector
            ),
            replacement
        );

        assertEq(
            registry.selectorChangeQueuedAt(
                ReferralRegistryV2RecordFacet.assignReferrer.selector
            ),
            0
        );

        vm.prank(
            vaultA
        );

        registry.assignReferrer(
            user1,
            refA
        );

        assertEq(
            registry.referrerOf(
                user1
            ),
            refA
        );
    }

    function test_selectorChange_afterFinalize_waitsThreeDays()
        public
    {
        _finalize();

        assertEq(
            registry.setupFinalizedAt(),
            BASE_TIME
        );

        address replacement = address(
            new ReferralRegistryV2RecordFacet()
        );

        vm.warp(
            BASE_TIME + 1 days
        );

        vm.expectEmit(
            true,
            true,
            true,
            true,
            address(registry)
        );

        emit SelectorsProposed(
            _assignSelector(),
            replacement,
            BASE_TIME + 1 days + SELECTOR_DELAY
        );

        registry.proposeSelectors(
            _assignSelector(),
            replacement
        );

        vm.warp(
            BASE_TIME + 1 days + SELECTOR_DELAY - 1
        );

        vm.expectRevert(
            SelectorTimelockNotElapsed.selector
        );

        registry.executeSelectorChanges(
            _assignSelector()
        );

        vm.warp(
            BASE_TIME + 1 days + SELECTOR_DELAY
        );

        registry.executeSelectorChanges(
            _assignSelector()
        );

        assertEq(
            registry.selectorToFacet(
                ReferralRegistryV2RecordFacet.assignReferrer.selector
            ),
            replacement
        );
    }

    function test_selectorChange_queuedDuringSetup_waitsFromTheFinalize()
        public
    {
        address replacement = address(
            new ReferralRegistryV2RecordFacet()
        );

        registry.proposeSelectors(
            _assignSelector(),
            replacement
        );

        vm.warp(
            BASE_TIME + 10 days
        );

        _finalize();

        vm.expectRevert(
            SelectorTimelockNotElapsed.selector
        );

        registry.executeSelectorChanges(
            _assignSelector()
        );

        vm.warp(
            BASE_TIME + 10 days + SELECTOR_DELAY - 1
        );

        vm.expectRevert(
            SelectorTimelockNotElapsed.selector
        );

        registry.executeSelectorChanges(
            _assignSelector()
        );

        vm.warp(
            BASE_TIME + 10 days + SELECTOR_DELAY
        );

        registry.executeSelectorChanges(
            _assignSelector()
        );

        assertEq(
            registry.selectorToFacet(
                ReferralRegistryV2RecordFacet.assignReferrer.selector
            ),
            replacement
        );
    }

    function test_selectorChange_toZero_unroutesTheSelector()
        public
    {
        registry.proposeSelectors(
            _assignSelector(),
            address(0)
        );

        vm.warp(
            BASE_TIME + SELECTOR_DELAY
        );

        registry.executeSelectorChanges(
            _assignSelector()
        );

        vm.prank(
            vaultA
        );

        vm.expectRevert(
            FacetNotFound.selector
        );

        registry.assignReferrer(
            user1,
            refA
        );
    }

    function test_RevertWhen_selectorChange_facetWithoutCode()
        public
    {
        registry.proposeSelectors(
            _assignSelector(),
            stranger
        );

        vm.warp(
            BASE_TIME + SELECTOR_DELAY
        );

        vm.expectRevert(
            ReferralRegistryV2Declarations.FacetWithoutCode.selector
        );

        registry.executeSelectorChanges(
            _assignSelector()
        );
    }

    function test_RevertWhen_executeSelectorChanges_nothingQueued()
        public
    {
        vm.expectRevert(
            NoSelectorChangeQueued.selector
        );

        registry.executeSelectorChanges(
            _assignSelector()
        );
    }

    function test_cancelSelectorProposal_clearsTheQueue()
        public
    {
        vm.expectRevert(
            NoSelectorChangeQueued.selector
        );

        registry.cancelSelectorProposal(
            ReferralRegistryV2RecordFacet.assignReferrer.selector
        );

        registry.proposeSelectors(
            _assignSelector(),
            stranger
        );

        vm.expectEmit(
            true,
            true,
            true,
            true,
            address(registry)
        );

        emit SelectorProposalCancelled(
            ReferralRegistryV2RecordFacet.assignReferrer.selector
        );

        registry.cancelSelectorProposal(
            ReferralRegistryV2RecordFacet.assignReferrer.selector
        );

        assertEq(
            registry.proposedSelectorFacet(
                ReferralRegistryV2RecordFacet.assignReferrer.selector
            ),
            address(0)
        );

        vm.expectRevert(
            NoSelectorChangeQueued.selector
        );

        registry.executeSelectorChanges(
            _assignSelector()
        );
    }

    function test_RevertWhen_selectorLane_notMaster()
        public
    {
        vm.prank(
            stranger
        );

        vm.expectRevert(
            NotMaster.selector
        );

        registry.proposeSelectors(
            _assignSelector(),
            stranger
        );

        vm.prank(
            stranger
        );

        vm.expectRevert(
            NotMaster.selector
        );

        registry.executeSelectorChanges(
            _assignSelector()
        );

        vm.prank(
            stranger
        );

        vm.expectRevert(
            NotMaster.selector
        );

        registry.cancelSelectorProposal(
            ReferralRegistryV2RecordFacet.assignReferrer.selector
        );
    }

    // ---- hook reads ----

    function test_hookReads_answerWithEveryFacetUnrouted()
        public
    {
        vm.prank(
            vaultA
        );

        registry.assignReferrer(
            user1,
            refA
        );

        vm.prank(
            refA
        );

        registry.setPayoutAddress(
            stranger
        );

        bytes4[] memory record = ReferralRegistryV2Selectors._recordSelectors();

        bytes4[] memory payout = ReferralRegistryV2Selectors._payoutSelectors();

        registry.proposeSelectors(
            record,
            address(0)
        );

        registry.proposeSelectors(
            payout,
            address(0)
        );

        vm.warp(
            BASE_TIME + SELECTOR_DELAY
        );

        registry.executeSelectorChanges(
            record
        );

        registry.executeSelectorChanges(
            payout
        );

        assertEq(
            registry.referrerOf(
                user1
            ),
            refA
        );

        assertEq(
            registry.effectiveReferrerOf(
                user1,
                vaultA
            ),
            refA
        );

        (
            address referrer,
            uint256 assignedAt,
            uint256 rank
        ) = registry.getReferrerPair(
            user1
        );

        assertEq(
            referrer,
            refA
        );

        assertEq(
            assignedAt,
            BASE_TIME
        );

        assertEq(
            rank,
            2
        );

        (
            address designated,
            uint256 stamp
        ) = registry.getPayoutDesignation(
            refA
        );

        assertEq(
            designated,
            stranger
        );

        assertEq(
            stamp,
            (BASE_TIME << 8) | 2
        );

        assertFalse(
            registry.seedsLatched()
        );

        assertFalse(
            registry.syncPeerQuarantined(
                1
            )
        );
    }

    function test_supportsInterface_receiverAndErc165Only()
        public
        view
    {
        assertTrue(
            registry.supportsInterface(
                type(IAny2EVMMessageReceiver).interfaceId
            )
        );

        assertTrue(
            registry.supportsInterface(
                type(IERC165).interfaceId
            )
        );

        assertFalse(
            registry.supportsInterface(
                0xffffffff
            )
        );
    }
}
