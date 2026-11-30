// SPDX-License-Identifier: UNLICENSED

pragma solidity =0.8.36;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";

import {ReferralRegistry} from "../../../src/registry/ReferralRegistry.sol";
import {IReferralRegistryV2Surface} from "./utils/IReferralRegistryV2Surface.sol";
import {ReferralRegistryV2Fixture} from "./utils/ReferralRegistryV2Fixture.sol";
import {ReferralRegistryV2Declarations} from "../../../src/registry/pending/ReferralRegistryV2Declarations.sol";
import {ReferralRegistryDeclarations} from "../../../src/registry/ReferralRegistryDeclarations.sol";

import {Client} from "@chainlink/contracts-ccip/contracts/libraries/Client.sol";

import {MockFlipVault} from "../ReferralRegistrySync.t.sol";

/**
 * @dev Tracked vault stand-in whose answer to every call is one byte, so
 * the registry's contribution probe cannot decode it.
 */
contract ShortAnswerVault {

    fallback()
        external
    {
        assembly {
            mstore(0, 0)
            return(0, 1)
        }
    }
}

/**
 * @dev The successor registry against a real predecessor: the import
 * mirrors a user's referrer, key, payout designation and flip markers,
 * repeats without effect, converges on a predecessor that changed, is
 * open to anyone and closes for good at `finalizeSyncSetup`; every
 * record writing lane reverts while the import is open; a registry with
 * no predecessor has no import and no gate; the finalize takes over the
 * predecessor's latches; and the cycle walk refuses a ring of up to 33
 * addresses, accepts a longer one and never loops on it.
 */
contract ReferralRegistryV2ImportTest is Test {

    event ReferralRecordImported(
        address indexed user,
        address indexed referrer,
        uint256 key,
        address payout,
        uint256 payoutStamp
    );

    event FlipMarked(
        address indexed vault,
        address indexed user,
        address indexed oldReferrer
    );

    event FlipCleared(
        address indexed vault,
        address indexed user,
        address indexed oldReferrer
    );

    event CorrectionsLatched();

    event SeedsLatched();

    uint256 internal constant BASE_TIME = 3_000 weeks + 1 hours;

    uint256 internal constant KEY_RANK_SHIFT = 8;

    uint256 internal constant SYNC_BUDGET = 2_000_000;

    address internal user1 = address(0xA1);

    address internal user2 = address(0xA2);

    address internal refA = address(0xB1);

    address internal refB = address(0xB2);

    address internal refC = address(0xB3);

    address internal payoutA = address(0xF1);

    address internal stranger = address(0xC1);

    address internal routerEoa = address(0xE3);

    MockFlipVault internal vaultOne;

    MockFlipVault internal vaultTwo;

    ReferralRegistry internal previous;

    IReferralRegistryV2Surface internal registry;

    function setUp()
        public
    {
        vm.warp(
            BASE_TIME
        );

        previous = new ReferralRegistry(
            address(this),
            0
        );

        vaultOne = new MockFlipVault();

        vaultTwo = new MockFlipVault();

        previous.setAllowedVault(
            address(vaultOne),
            true
        );

        previous.setAllowedVault(
            address(vaultTwo),
            true
        );

        vm.prank(
            address(vaultOne)
        );

        previous.assignReferrer(
            user1,
            refA
        );

        vm.prank(
            address(vaultOne)
        );

        previous.assignReferrer(
            user2,
            refB
        );

        vm.prank(
            address(vaultOne)
        );

        previous.mergeReferrer(
            user2,
            refC,
            BASE_TIME - 1 days,
            1
        );

        vm.prank(
            refA
        );

        previous.setPayoutAddress(
            payoutA
        );

        registry = ReferralRegistryV2Fixture._deploy(
            address(this),
            0,
            address(previous)
        );

        registry.setAllowedVault(
            address(vaultOne),
            true
        );

        registry.setAllowedVault(
            address(vaultTwo),
            true
        );
    }

    // ---- helpers ----

    function _users()
        internal
        view
        returns (address[] memory users)
    {
        users = new address[](3);

        users[0] = user1;

        users[1] = user2;

        users[2] = refA;
    }

    function _one(
        address _user
    )
        internal
        pure
        returns (address[] memory users)
    {
        users = new address[](1);

        users[0] = _user;
    }

    function _assertMirrors(
        address _user
    )
        internal
        view
    {
        assertEq(
            registry.referrerOf(
                _user
            ),
            previous.referrerOf(
                _user
            )
        );

        assertEq(
            registry.referrerKey(
                _user
            ),
            previous.referrerKey(
                _user
            )
        );

        assertEq(
            registry.payoutAddress(
                _user
            ),
            previous.payoutAddress(
                _user
            )
        );

        assertEq(
            registry.payoutStamp(
                _user
            ),
            previous.payoutStamp(
                _user
            )
        );

        assertEq(
            registry.pendingFlip(
                address(vaultOne),
                _user
            ),
            previous.pendingFlip(
                address(vaultOne),
                _user
            )
        );

        assertEq(
            registry.pendingFlip(
                address(vaultTwo),
                _user
            ),
            previous.pendingFlip(
                address(vaultTwo),
                _user
            )
        );

        assertEq(
            registry.effectiveReferrerOf(
                _user,
                address(vaultOne)
            ),
            previous.effectiveReferrerOf(
                _user,
                address(vaultOne)
            )
        );
    }

    function _finalize()
        internal
    {
        registry.setCcipRouter(
            routerEoa
        );

        registry.finalizeSyncSetup();
    }

    function _buildLine(
        IReferralRegistryV2Surface _registry,
        address _vault,
        uint256 _count
    )
        internal
        returns (address[] memory line)
    {
        line = new address[](
            _count
        );

        for (uint256 i; i < _count; ++i) {
            line[i] = address(
                uint160(0x700000 + i)
            );
        }

        for (uint256 i; i + 1 < _count; ++i) {

            vm.prank(
                _vault
            );

            _registry.assignReferrer(
                line[i],
                line[i + 1]
            );
        }
    }

    // ---- import ----

    function test_previousRegistry_isTheConstructorArgument()
        public
        view
    {
        assertEq(
            registry.PREVIOUS_REGISTRY(),
            address(previous)
        );
    }

    function test_importRecords_mirrorsPairKeyPayoutAndMarkers()
        public
    {
        assertEq(
            previous.pendingFlip(
                address(vaultOne),
                user2
            ),
            refB
        );

        vm.expectEmit(
            true,
            true,
            true,
            true,
            address(registry)
        );

        emit ReferralRecordImported(
            user1,
            refA,
            (BASE_TIME << KEY_RANK_SHIFT) | 0,
            address(0),
            0
        );

        vm.expectEmit(
            true,
            true,
            true,
            true,
            address(registry)
        );

        emit FlipMarked(
            address(vaultOne),
            user2,
            refB
        );

        vm.expectEmit(
            true,
            true,
            true,
            true,
            address(registry)
        );

        emit FlipMarked(
            address(vaultTwo),
            user2,
            refB
        );

        vm.expectEmit(
            true,
            true,
            true,
            true,
            address(registry)
        );

        emit ReferralRecordImported(
            user2,
            refC,
            ((BASE_TIME - 1 days) << KEY_RANK_SHIFT) | 1,
            address(0),
            0
        );

        vm.expectEmit(
            true,
            true,
            true,
            true,
            address(registry)
        );

        emit ReferralRecordImported(
            refA,
            address(0),
            0,
            payoutA,
            (BASE_TIME << KEY_RANK_SHIFT) | 0
        );

        registry.importRecords(
            _users()
        );

        _assertMirrors(
            user1
        );

        _assertMirrors(
            user2
        );

        _assertMirrors(
            refA
        );

        assertEq(
            registry.referrerOf(
                user2
            ),
            refC
        );

        assertEq(
            registry.effectiveReferrerOf(
                user2,
                address(vaultOne)
            ),
            refB
        );

        assertEq(
            registry.payoutAddress(
                refA
            ),
            payoutA
        );
    }

    function test_importRecords_repeated_writesAndEmitsNothing()
        public
    {
        registry.importRecords(
            _users()
        );

        vm.recordLogs();

        registry.importRecords(
            _users()
        );

        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(
            logs.length,
            0
        );
    }

    function test_importRecords_unknownUserAndEmptyList_emitNothing()
        public
    {
        vm.recordLogs();

        registry.importRecords(
            new address[](0)
        );

        registry.importRecords(
            _one(
                stranger
            )
        );

        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(
            logs.length,
            0
        );

        assertEq(
            registry.referrerOf(
                stranger
            ),
            address(0)
        );
    }

    function test_importRecords_byAnyCaller()
        public
    {
        vm.prank(
            stranger
        );

        registry.importRecords(
            _users()
        );

        _assertMirrors(
            user1
        );
    }

    function test_importRecords_afterPredecessorChanged_convergesOnIt()
        public
    {
        registry.importRecords(
            _users()
        );

        previous.pokeMigration(
            user2
        );

        assertEq(
            previous.pendingFlip(
                address(vaultOne),
                user2
            ),
            address(0)
        );

        vm.prank(
            address(vaultOne)
        );

        previous.mergeReferrer(
            refA,
            user1,
            BASE_TIME - 2 days,
            1
        );

        assertEq(
            previous.referrerOf(
                user1
            ),
            address(0)
        );

        assertEq(
            previous.referrerOf(
                refA
            ),
            user1
        );

        vm.warp(
            BASE_TIME + 1
        );

        vm.prank(
            refA
        );

        previous.setPayoutAddress(
            stranger
        );

        vm.expectEmit(
            true,
            true,
            true,
            true,
            address(registry)
        );

        emit FlipCleared(
            address(vaultOne),
            user2,
            refB
        );

        registry.importRecords(
            _users()
        );

        _assertMirrors(
            user1
        );

        _assertMirrors(
            user2
        );

        _assertMirrors(
            refA
        );

        assertEq(
            registry.referrerOf(
                user1
            ),
            address(0)
        );

        assertEq(
            registry.referrerKey(
                user1
            ),
            0
        );

        assertEq(
            registry.payoutAddress(
                refA
            ),
            stranger
        );
    }

    function test_importRecords_markerOfUntrackedVault_isNotCopied()
        public
    {
        IReferralRegistryV2Surface narrow = ReferralRegistryV2Fixture._deploy(
            address(this),
            0,
            address(previous)
        );

        narrow.setAllowedVault(
            address(vaultOne),
            true
        );

        narrow.importRecords(
            _users()
        );

        assertEq(
            narrow.pendingFlip(
                address(vaultOne),
                user2
            ),
            refB
        );

        assertEq(
            narrow.pendingFlip(
                address(vaultTwo),
                user2
            ),
            address(0)
        );
    }

    function test_RevertWhen_importRecords_afterFinalize()
        public
    {
        registry.importRecords(
            _users()
        );

        _finalize();

        vm.expectRevert(
            ReferralRegistryV2Declarations.ImportClosed.selector
        );

        registry.importRecords(
            _users()
        );
    }

    function test_RevertWhen_importRecords_withoutPredecessor()
        public
    {
        IReferralRegistryV2Surface fresh = ReferralRegistryV2Fixture._deploy(
            address(this),
            0,
            address(0)
        );

        vm.expectRevert(
            ReferralRegistryV2Declarations.ImportClosed.selector
        );

        fresh.importRecords(
            _users()
        );
    }

    // ---- gates while the import is open ----

    function test_RevertWhen_importOpen_assignReferrer()
        public
    {
        vm.prank(
            address(vaultOne)
        );

        vm.expectRevert(
            ReferralRegistryV2Declarations.ImportOpen.selector
        );

        registry.assignReferrer(
            stranger,
            refA
        );
    }

    function test_RevertWhen_importOpen_mergeReferrer()
        public
    {
        vm.prank(
            address(vaultOne)
        );

        vm.expectRevert(
            ReferralRegistryV2Declarations.ImportOpen.selector
        );

        registry.mergeReferrer(
            stranger,
            refA,
            BASE_TIME - 1 days,
            1
        );
    }

    function test_RevertWhen_importOpen_ccipReceive()
        public
    {
        Client.Any2EVMMessage memory message;

        vm.expectRevert(
            ReferralRegistryV2Declarations.ImportOpen.selector
        );

        registry.ccipReceive(
            message
        );
    }

    function test_RevertWhen_importOpen_setPayoutAddress()
        public
    {
        vm.prank(
            refA
        );

        vm.expectRevert(
            ReferralRegistryV2Declarations.ImportOpen.selector
        );

        registry.setPayoutAddress(
            payoutA
        );
    }

    function test_RevertWhen_importOpen_proposeCorrectReferrer()
        public
    {
        vm.expectRevert(
            ReferralRegistryV2Declarations.ImportOpen.selector
        );

        registry.proposeCorrectReferrer(
            user1,
            refB
        );
    }

    function test_afterFinalize_lanesOpenAndImportedPairIsWriteOnce()
        public
    {
        registry.importRecords(
            _users()
        );

        _finalize();

        vm.prank(
            address(vaultOne)
        );

        registry.assignReferrer(
            user1,
            refB
        );

        assertEq(
            registry.referrerOf(
                user1
            ),
            refA
        );

        vm.prank(
            address(vaultOne)
        );

        registry.assignReferrer(
            stranger,
            refA
        );

        assertEq(
            registry.referrerOf(
                stranger
            ),
            refA
        );

        vm.warp(
            BASE_TIME + 1
        );

        vm.prank(
            refA
        );

        registry.setPayoutAddress(
            stranger
        );

        assertEq(
            registry.payoutAddress(
                refA
            ),
            stranger
        );

        registry.proposeCorrectReferrer(
            user1,
            refB
        );

        assertEq(
            registry.proposedCorrection(
                user1
            ),
            refB
        );

        registry.pokeMigration(
            user2
        );

        assertEq(
            vaultOne.lastOldReferrer(),
            refB
        );

        assertEq(
            vaultOne.lastNewReferrer(),
            refC
        );

        assertEq(
            registry.pendingFlip(
                address(vaultOne),
                user2
            ),
            address(0)
        );
    }

    function test_withoutPredecessor_lanesOpenBeforeFinalize()
        public
    {
        IReferralRegistryV2Surface fresh = ReferralRegistryV2Fixture._deploy(
            address(this),
            0,
            address(0)
        );

        fresh.setAllowedVault(
            address(vaultOne),
            true
        );

        vm.prank(
            address(vaultOne)
        );

        fresh.assignReferrer(
            user1,
            refA
        );

        assertEq(
            fresh.referrerOf(
                user1
            ),
            refA
        );

        vm.prank(
            refA
        );

        fresh.setPayoutAddress(
            payoutA
        );

        assertEq(
            fresh.payoutAddress(
                refA
            ),
            payoutA
        );
    }

    // ---- latches at the finalize ----

    function test_finalizeSyncSetup_takesOverBothLatches()
        public
    {
        previous.latchCorrections();

        previous.latchSeeds();

        registry.setCcipRouter(
            routerEoa
        );

        vm.expectEmit(
            false,
            false,
            false,
            true,
            address(registry)
        );

        emit CorrectionsLatched();

        vm.expectEmit(
            false,
            false,
            false,
            true,
            address(registry)
        );

        emit SeedsLatched();

        registry.finalizeSyncSetup();

        assertTrue(
            registry.correctionsLatched()
        );

        assertTrue(
            registry.seedsLatched()
        );
    }

    function test_finalizeSyncSetup_takesOverOnlyTheSetLatch()
        public
    {
        previous.latchSeeds();

        _finalize();

        assertFalse(
            registry.correctionsLatched()
        );

        assertTrue(
            registry.seedsLatched()
        );
    }

    function test_finalizeSyncSetup_unlatchedPredecessor_latchesNothing()
        public
    {
        _finalize();

        assertFalse(
            registry.correctionsLatched()
        );

        assertFalse(
            registry.seedsLatched()
        );
    }

    function test_finalizeSyncSetup_alreadyLatchedLocally_emitsNoLatchEvent()
        public
    {
        previous.latchCorrections();

        previous.latchSeeds();

        registry.latchCorrections();

        registry.latchSeeds();

        registry.setCcipRouter(
            routerEoa
        );

        vm.recordLogs();

        registry.finalizeSyncSetup();

        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(
            logs.length,
            1
        );

        assertTrue(
            registry.correctionsLatched()
        );

        assertTrue(
            registry.seedsLatched()
        );
    }

    function test_RevertWhen_importOpen_pokes()
        public
    {
        vm.expectRevert(
            ReferralRegistryV2Declarations.ImportOpen.selector
        );

        registry.pokeMigration(
            user2
        );

        vm.expectRevert(
            ReferralRegistryV2Declarations.ImportOpen.selector
        );

        registry.pokeMigrationAt(
            user2,
            address(vaultOne)
        );
    }

    function test_constructor_takesOverALatchAlreadySet()
        public
    {
        previous.latchSeeds();

        vm.expectEmit(
            false,
            false,
            false,
            true
        );

        emit SeedsLatched();

        IReferralRegistryV2Surface late = ReferralRegistryV2Fixture._deploy(
            address(this),
            0,
            address(previous)
        );

        assertTrue(
            late.seedsLatched()
        );

        assertFalse(
            late.correctionsLatched()
        );

        previous.latchCorrections();

        late = ReferralRegistryV2Fixture._deploy(
            address(this),
            0,
            address(previous)
        );

        assertTrue(
            late.correctionsLatched()
        );
    }

    function test_RevertWhen_importOpen_broadcastAndPush()
        public
    {
        registry.importRecords(
            _users()
        );

        uint64[] memory lanes = new uint64[](1);

        lanes[0] = 7_777;

        vm.expectRevert(
            ReferralRegistryV2Declarations.ImportOpen.selector
        );

        registry.broadcastSync(
            user1,
            lanes
        );

        vm.expectRevert(
            ReferralRegistryV2Declarations.ImportOpen.selector
        );

        registry.pushPayoutAddress(
            refA
        );
    }

    function test_adminLane_proposalFromTheSetup_waitsFromTheFinalize()
        public
    {
        registry.setCcipRouter(
            routerEoa
        );

        registry.proposeCcipRouter(
            stranger
        );

        vm.warp(
            BASE_TIME + 10 days
        );

        registry.finalizeSyncSetup();

        vm.expectRevert(
            ReferralRegistryDeclarations.CcipRouterTimelockNotElapsed.selector
        );

        registry.executeCcipRouterChange();

        vm.warp(
            BASE_TIME + 13 days - 1
        );

        vm.expectRevert(
            ReferralRegistryDeclarations.CcipRouterTimelockNotElapsed.selector
        );

        registry.executeCcipRouterChange();

        vm.warp(
            BASE_TIME + 13 days
        );

        registry.executeCcipRouterChange();

        assertEq(
            registry.ccipRouter(),
            stranger
        );
    }

    function test_merge_vaultWithShortAnswer_isMarkedLikeAVaultWithCredit()
        public
    {
        IReferralRegistryV2Surface fresh = ReferralRegistryV2Fixture._deploy(
            address(this),
            0,
            address(0)
        );

        ShortAnswerVault shortVault = new ShortAnswerVault();

        fresh.setAllowedVault(
            address(shortVault),
            true
        );

        vm.prank(
            address(shortVault)
        );

        fresh.assignReferrer(
            user1,
            refA
        );

        vm.prank(
            address(shortVault)
        );

        fresh.mergeReferrer(
            user1,
            refB,
            BASE_TIME - 1 days,
            1
        );

        assertEq(
            fresh.referrerOf(
                user1
            ),
            refB
        );

        assertEq(
            fresh.pendingFlip(
                address(shortVault),
                user1
            ),
            refA
        );
    }

    // ---- worst case sync delivery ----

    function test_gas_ccipReceive_eightTrackedVaults_worstCases()
        public
    {
        IReferralRegistryV2Surface wide = ReferralRegistryV2Fixture._deploy(
            address(this),
            0,
            address(0)
        );

        address[] memory wideVaults = new address[](8);

        for (uint256 i; i < 8; ++i) {

            wideVaults[i] = address(
                new MockFlipVault()
            );

            wide.setAllowedVault(
                wideVaults[i],
                true
            );
        }

        wide.setCcipRouter(
            routerEoa
        );

        wide.proposeSyncPeer(
            7_777,
            address(0xE2)
        );

        wide.executeSyncPeerChange(
            7_777
        );

        vm.startPrank(
            wideVaults[0]
        );

        wide.assignReferrer(
            user1,
            refA
        );

        wide.assignReferrer(
            refB,
            user1
        );

        wide.assignReferrer(
            user2,
            refA
        );

        vm.stopPrank();

        address lower = refC;

        for (uint256 i; i < 40; ++i) {

            address upper = address(
                uint160(0x800000 + i)
            );

            vm.prank(
                wideVaults[0]
            );

            wide.assignReferrer(
                lower,
                upper
            );

            lower = upper;
        }

        uint256 dissolveAndFlip = _deliverColdSync(
            wide,
            wideVaults,
            0xD001,
            user1,
            refB
        );

        uint256 walkAndFlip = _deliverColdSync(
            wide,
            wideVaults,
            0xD002,
            user2,
            refC
        );

        emit log_named_uint(
            "GAS|sync, 8 tracked vaults, mutual dissolve plus flip",
            dissolveAndFlip
        );

        emit log_named_uint(
            "GAS|sync, 8 tracked vaults, 32 link walk plus flip",
            walkAndFlip
        );

        assertEq(
            wide.referrerOf(
                user1
            ),
            refB
        );

        assertEq(
            wide.referrerOf(
                refB
            ),
            address(0)
        );

        assertEq(
            wide.referrerOf(
                user2
            ),
            refC
        );

        assertLt(
            dissolveAndFlip,
            SYNC_BUDGET
        );

        assertLt(
            walkAndFlip,
            SYNC_BUDGET
        );
    }

    function _deliverColdSync(
        IReferralRegistryV2Surface _wide,
        address[] memory _wideVaults,
        uint256 _messageId,
        address _user,
        address _referrer
    )
        internal
        returns (uint256 gasUsed)
    {
        Client.Any2EVMMessage memory message = Client.Any2EVMMessage({
            messageId: bytes32(_messageId),
            sourceChainSelector: 7_777,
            sender: abi.encode(address(0xE2)),
            data: abi.encode(
                uint256(1),
                _user,
                _referrer,
                BASE_TIME - 1 days,
                uint256(1)
            ),
            destTokenAmounts: new Client.EVMTokenAmount[](0)
        });

        vm.cool(
            address(_wide)
        );

        for (uint256 i; i < _wideVaults.length; ++i) {
            vm.cool(
                _wideVaults[i]
            );
        }

        vm.prank(
            routerEoa
        );

        uint256 gasBefore = gasleft();

        _wide.ccipReceive(
            message
        );

        gasUsed = gasBefore
            - gasleft();
    }

    // ---- the bounded cycle walk ----

    function test_RevertWhen_assignReferrer_closesRingOfThirtyThree()
        public
    {
        _finalize();

        address[] memory line = _buildLine(
            registry,
            address(vaultOne),
            33
        );

        vm.prank(
            address(vaultOne)
        );

        vm.expectRevert(
            ReferralRegistryDeclarations.InvalidReferrer.selector
        );

        registry.assignReferrer(
            line[32],
            line[0]
        );
    }

    function test_assignReferrer_ringOfThirtyFour_acceptedAndNeverLoops()
        public
    {
        _finalize();

        address[] memory line = _buildLine(
            registry,
            address(vaultOne),
            34
        );

        vm.prank(
            address(vaultOne)
        );

        registry.assignReferrer(
            line[33],
            line[0]
        );

        assertEq(
            registry.referrerOf(
                line[33]
            ),
            line[0]
        );

        vm.cool(
            address(registry)
        );

        vm.prank(
            address(vaultOne)
        );

        registry.assignReferrer{gas: 200_000}(
            stranger,
            line[5]
        );

        assertEq(
            registry.referrerOf(
                stranger
            ),
            line[5]
        );

        vm.cool(
            address(registry)
        );

        vm.prank(
            address(vaultOne)
        );

        registry.mergeReferrer{gas: 300_000}(
            user1,
            line[7],
            BASE_TIME - 1 days,
            1
        );

        assertEq(
            registry.referrerOf(
                user1
            ),
            line[7]
        );
    }

    function test_proposeAndExecuteCorrection_underDeepChain_fitFixedGas()
        public
    {
        _finalize();

        address[] memory line = _buildLine(
            registry,
            address(vaultOne),
            500
        );

        vm.prank(
            address(vaultOne)
        );

        registry.assignReferrer(
            user1,
            refA
        );

        vm.cool(
            address(registry)
        );

        registry.proposeCorrectReferrer{gas: 250_000}(
            user1,
            line[0]
        );

        vm.warp(
            BASE_TIME + 3 days
        );

        vm.cool(
            address(registry)
        );

        registry.executeCorrectReferrer{gas: 400_000}(
            user1
        );

        assertEq(
            registry.referrerOf(
                user1
            ),
            line[0]
        );
    }
}
