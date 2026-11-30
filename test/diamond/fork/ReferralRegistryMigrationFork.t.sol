// SPDX-License-Identifier: UNLICENSED

pragma solidity =0.8.36;

import {Test} from "forge-std/Test.sol";

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Client} from "@chainlink/contracts-ccip/contracts/libraries/Client.sol";

import {MigrateReferralRegistry} from "../../../script/registry/MigrateReferralRegistry.s.sol";
import {UpgradeCohortHookDisarmBlock} from "../../../script/diamond/UpgradeCohortHookDisarmBlock.s.sol";

import {WiseTelecomNodesDiamondErrors} from "../../../src/diamond/vault/WiseTelecomNodesDiamondErrors.sol";

import {ReferralRegistry} from "../../../src/registry/ReferralRegistry.sol";
import {ReferralRegistryV2} from "../../../src/registry/pending/ReferralRegistryV2.sol";
import {ReferralRegistryV2Declarations} from "../../../src/registry/pending/ReferralRegistryV2Declarations.sol";
import {ReferralRegistryV2RecordFacet} from "../../../src/registry/pending/ReferralRegistryV2RecordFacet.sol";
import {ReferralRegistryV2SyncFacet} from "../../../src/registry/pending/ReferralRegistryV2SyncFacet.sol";
import {AdminFacet} from "../../../src/diamond/vault/facets/AdminFacet.sol";
import {ReferralFacet} from "../../../src/diamond/vault/facets/ReferralFacet.sol";
import {CohortRecorderFacet} from "../../../src/diamond/vault/facets/CohortRecorderFacet.sol";

interface IWtnMigrationVault {

    function master()
        external
        view
        returns (address);

    function proposeOwner(
        address _proposedOwner
    )
        external;

    function claimOwnership()
        external;

    function transferHookFacet()
        external
        view
        returns (address);

    function paused()
        external
        view
        returns (bool);

    function USD_TOKEN()
        external
        view
        returns (address);
}

/**
 * @dev The migration script with its three seams turned for a fork: the
 * broadcast becomes a prank of the live master, the successor records
 * stay in memory and the import list is the one on disk, not fetched
 * again, unless a test sets another.
 */
contract MigrateReferralRegistryRehearsal is MigrateReferralRegistry {

    mapping(bytes32 => address) internal successors;

    function setSuccessor(
        string memory _network,
        address _successor
    )
        external
    {
        successors[keccak256(bytes(_network))] = _successor;
    }

    function successorOf(
        string memory _network
    )
        external
        view
        returns (address)
    {
        return successors[keccak256(bytes(_network))];
    }

    function vaultsOf(
        string memory _network
    )
        external
        returns (address[] memory)
    {
        return _vaultsOf(
            _network
        );
    }

    function selectorOf(
        string memory _network
    )
        external
        returns (uint64)
    {
        return _loadCcipChainSelector(
            _network
        );
    }

    function importUsers(
        string memory _network
    )
        external
        returns (address[] memory)
    {
        return _importUsers(
            _network
        );
    }

    address[] internal extraUsers;

    function addImportUser(
        address _user
    )
        external
    {
        extraUsers.push(
            _user
        );
    }

    function _importUsers(
        string memory _network
    )
        internal
        override
        returns (address[] memory users)
    {
        address[] memory listed = super._importUsers(
            _network
        );

        users = new address[](
            listed.length + extraUsers.length
        );

        for (uint256 i; i < listed.length; ++i) {
            users[i] = listed[i];
        }

        for (uint256 i; i < extraUsers.length; ++i) {
            users[listed.length + i] = extraUsers[i];
        }
    }

    function _fetchImportList(
        string memory,
        bool
    )
        internal
        override
    {}

    function _recording()
        internal
        pure
        override
        returns (bool)
    {
        return true;
    }

    function _chainHead()
        internal
        view
        override
        returns (uint256)
    {
        return block.number;
    }

    mapping(bytes32 => address[]) internal pausedVaults;

    function _recordPausedByScript(
        string memory _network,
        address[] memory _vaults
    )
        internal
        override
    {
        pausedVaults[keccak256(bytes(_network))] = _vaults;
    }

    function _pausedByScript(
        string memory _network
    )
        internal
        view
        override
        returns (address[] memory)
    {
        return pausedVaults[keccak256(bytes(_network))];
    }

    function pausedByScript(
        string memory _network
    )
        external
        view
        returns (address[] memory)
    {
        return pausedVaults[keccak256(bytes(_network))];
    }

    mapping(bytes32 => uint256) internal swapBlocks;

    uint256 internal listEnd = type(uint256).max;

    function setListEnd(
        uint256 _block
    )
        external
    {
        listEnd = _block;
    }

    function swapBlockOf(
        string memory _network
    )
        external
        view
        returns (uint256)
    {
        return swapBlocks[keccak256(bytes(_network))];
    }

    function _recordSwapBlock(
        string memory _network,
        uint256 _block
    )
        internal
        override
    {
        swapBlocks[keccak256(bytes(_network))] = _block;
    }

    function _swapBlockOf(
        string memory _network
    )
        internal
        view
        override
        returns (uint256)
    {
        return swapBlocks[keccak256(bytes(_network))];
    }

    function _importToBlock(
        string memory
    )
        internal
        view
        override
        returns (uint256)
    {
        return listEnd;
    }

    function _begin(
        address _master
    )
        internal
        override
    {
        vm.startPrank(
            _master
        );
    }

    function _end()
        internal
        override
    {
        vm.stopPrank();
    }

    function _successorOf(
        string memory _network
    )
        internal
        view
        override
        returns (address)
    {
        return successors[keccak256(bytes(_network))];
    }

    function _recordSuccessor(
        string memory _network,
        address _successor
    )
        internal
        override
    {
        successors[keccak256(bytes(_network))] = _successor;
    }
}

/**
 * @dev Rehearsal of the registry move on a fork of one live chain, at
 * the head, through the migration script itself and the live master:
 * deploy the successor diamond next to the live registry, queue the
 * pointer on every live vault, import the recorded users, wait the three
 * days and cut over. The checks pin that every listed user's record and
 * every flip marker equals the live registry's, that every vault points
 * at the successor in the arming and pause state it had, that a holder
 * credited before the move still resolves to a referrer, and that after
 * the move a referral deposit, a registry sync at its 300,000 gas budget
 * and a selector change behave on the live vaults under a referrer chain
 * of 400. The disarm block round is executed on every vault of the chain
 * first, through its own upgrade script, as the cutover order has it: a
 * transfer between the swap and the finish is refused, and one after the
 * re-arm is synced by the unpause phase.
 */
abstract contract ReferralRegistryMigrationForkBase is Test {

    uint256 internal constant POINTER_DELAY = 3 days;

    uint64 internal constant FAKE_PEER_SELECTOR = 9_999;

    address internal constant FAKE_PEER = address(0xFEE1);

    address internal constant SPAN_REFEREE = address(0xAA7701);

    address internal constant LATE_REFEREE = address(0xAA7702);

    address internal constant SPAN_REFERRER = address(0xBB7701);

    address internal constant SPAN_SINK = address(0xCC7701);

    uint256 internal constant SPAN_STAKE = 5_000 * 1e6;

    address internal spanVault;

    MigrateReferralRegistryRehearsal internal rehearsal;

    ReferralRegistry internal previous;

    ReferralRegistryV2 internal successor;

    address[] internal vaults;

    address[] internal users;

    bool[] internal armedBefore;

    bool[] internal pausedBefore;

    address internal master;

    function _network()
        internal
        pure
        virtual
        returns (string memory);

    function setUp()
        public
    {
        vm.createSelectFork(
            _network()
        );

        rehearsal = new MigrateReferralRegistryRehearsal();

        vm.makePersistent(
            address(rehearsal)
        );

        previous = ReferralRegistry(
            vm.parseJsonAddress(
                vm.readFile(
                    string.concat(
                        "config/registry.",
                        _network(),
                        ".json"
                    )
                ),
                ".registry"
            )
        );

        master = previous.master();

        vaults = rehearsal.vaultsOf(
            _network()
        );

        users = rehearsal.importUsers(
            _network()
        );

        for (uint256 i; i < vaults.length; ++i) {

            armedBefore.push(
                CohortRecorderFacet(vaults[i]).getCohortSyncEnabled()
            );

            pausedBefore.push(
                IWtnMigrationVault(vaults[i]).paused()
            );
        }

        _stageDisarmBlockRound();

        rehearsal.deploy();

        successor = ReferralRegistryV2(
            payable(
                rehearsal.successorOf(
                    _network()
                )
            )
        );

        string[4] memory mesh = [
            "mainnet",
            "base",
            "arbitrum",
            "robinhood"
        ];

        for (uint256 i; i < mesh.length; ++i) {

            if (keccak256(bytes(mesh[i])) == keccak256(bytes(_network()))) {
                continue;
            }

            rehearsal.setSuccessor(
                mesh[i],
                address(
                    uint160(0xFA4E0000 + i)
                )
            );
        }

        rehearsal.wirePeers();

        for (uint256 i; i < mesh.length; ++i) {

            if (keccak256(bytes(mesh[i])) == keccak256(bytes(_network()))) {
                continue;
            }

            uint64 selector = rehearsal.selectorOf(
                mesh[i]
            );

            assertEq(
                successor.syncPeerEnabled(selector),
                ReferralRegistry(successor.PREVIOUS_REGISTRY()).syncPeerEnabled(selector),
                "the successor has the lanes of the predecessor and no other"
            );
        }

        rehearsal.proposePointers();

        rehearsal.importRecords();

        vm.warp(
            block.timestamp + POINTER_DELAY + 1
        );

        vm.expectRevert(
            bytes("MigrateReferralRegistry: run swap() first, a vault is still on the predecessor")
        );

        rehearsal.sealSwap();

        if (_openVault() != address(0)) {

            vm.expectRevert(
                bytes("MigrateReferralRegistry: a vault of this chain is open, run pauseVaults() on every chain first")
            );

            rehearsal.swap();
        }

        vm.expectRevert(
            bytes("MigrateReferralRegistry: run finish() first, the successor is not finalized")
        );

        rehearsal.unpauseVaults();

        _stageSpanReferee();

        rehearsal.pauseVaults();

        rehearsal.pauseVaults();

        uint256 openBefore;

        for (uint256 i; i < vaults.length; ++i) {

            assertTrue(
                IWtnMigrationVault(vaults[i]).paused(),
                "vault open after the pause phase"
            );

            if (pausedBefore[i] == false) {
                ++openBefore;
            }
        }

        assertEq(
            rehearsal.pausedByScript(
                _network()
            ).length,
            openBefore,
            "the record holds exactly the vaults the script paused"
        );

        rehearsal.swap();

        assertEq(
            rehearsal.swapBlockOf(
                _network()
            ),
            0,
            "swap records no block"
        );

        vm.expectRevert(
            bytes("MigrateReferralRegistry: the import list does not reach the sealed swap block, run sealSwap() or wait for the confirmation margin")
        );

        rehearsal.finish();

        if (spanVault != address(0)) {

            vm.expectRevert(
                WiseTelecomNodesDiamondErrors.CohortSyncDisabled.selector
            );

            vm.prank(
                SPAN_REFEREE
            );

            IERC20(spanVault).transfer(
                SPAN_SINK,
                SPAN_STAKE
            );

            assertEq(
                CohortRecorderFacet(spanVault).getTrackedContribution(SPAN_REFEREE),
                SPAN_STAKE,
                "a transfer in the span is refused"
            );
        }

        vm.roll(
            block.number + 3
        );

        rehearsal.sealSwap();

        assertEq(
            rehearsal.swapBlockOf(
                _network()
            ),
            block.number,
            "sealed block"
        );

        rehearsal.setListEnd(
            block.number - 1
        );

        vm.expectRevert(
            bytes("MigrateReferralRegistry: the import list does not reach the sealed swap block, run sealSwap() or wait for the confirmation margin")
        );

        rehearsal.finish();

        rehearsal.setListEnd(
            block.number
        );

        rehearsal.finish();

        if (spanVault != address(0)) {
            assertFalse(
                successor.syncInitialized(),
                "the run that imports a referrer does not finalize"
            );
        }

        rehearsal.finish();

        assertTrue(
            successor.syncInitialized(),
            "the second run finalizes"
        );

        if (spanVault != address(0)) {

            vm.prank(
                LATE_REFEREE
            );

            IERC20(spanVault).transfer(
                SPAN_SINK,
                SPAN_STAKE
            );

            assertEq(
                CohortRecorderFacet(spanVault).getTrackedContribution(LATE_REFEREE),
                SPAN_STAKE,
                "a transfer on the armed vault leaves the sender behind its balance"
            );
        }

        for (uint256 i; i < vaults.length; ++i) {
            assertTrue(
                IWtnMigrationVault(vaults[i]).paused(),
                "vault open after the finish"
            );
        }

        rehearsal.unpauseVaults();

        rehearsal.unpauseVaults();
    }

    function _stageDisarmBlockRound()
        internal
    {
        string[4] memory products = [
            "usdc",
            "usdt",
            "usdg",
            "wsnusdc"
        ];

        (
            address operator,
            uint256 operatorPk
        ) = makeAddrAndKey(
            "disarmBlockOperator"
        );

        vm.setEnv(
            "PRIVATE_KEY",
            vm.toString(
                operatorPk
            )
        );

        UpgradeCohortHookDisarmBlock round = new UpgradeCohortHookDisarmBlock();

        address[4] memory owners;

        for (uint256 i; i < products.length; ++i) {

            address vault = _vaultOfProduct(
                products[i]
            );

            if (vault == address(0)) {
                continue;
            }

            owners[i] = IWtnMigrationVault(vault).master();

            vm.prank(
                owners[i]
            );

            IWtnMigrationVault(vault).proposeOwner(
                operator
            );

            vm.prank(
                operator
            );

            IWtnMigrationVault(vault).claimOwnership();

            vm.setEnv(
                "VAULT_PRODUCT",
                products[i]
            );

            round.propose();
        }

        vm.warp(
            block.timestamp + POINTER_DELAY + 1
        );

        for (uint256 i; i < products.length; ++i) {

            address vault = _vaultOfProduct(
                products[i]
            );

            if (vault == address(0)) {
                continue;
            }

            address liveHook = IWtnMigrationVault(vault).transferHookFacet();

            vm.setEnv(
                "VAULT_PRODUCT",
                products[i]
            );

            round.execute();

            assertTrue(
                IWtnMigrationVault(vault).transferHookFacet() != liveHook,
                "the disarm block hook is installed before the move"
            );

            vm.prank(
                operator
            );

            IWtnMigrationVault(vault).proposeOwner(
                owners[i]
            );

            vm.prank(
                owners[i]
            );

            IWtnMigrationVault(vault).claimOwnership();
        }
    }

    function _vaultOfProduct(
        string memory _product
    )
        internal
        returns (address)
    {
        string memory path = string.concat(
            "config/vault.",
            _product,
            ".",
            _network(),
            ".json"
        );

        if (vm.exists(path) == false) {
            return address(0);
        }

        return vm.parseJsonAddress(
            vm.readFile(
                path
            ),
            ".diamond"
        );
    }

    function _stageSpanReferee()
        internal
    {
        address vault = _openVault();

        if (vault == address(0)) {
            return;
        }

        spanVault = vault;

        _depositSpanStake(
            vault,
            SPAN_REFEREE
        );

        _depositSpanStake(
            vault,
            LATE_REFEREE
        );

        users = rehearsal.importUsers(
            _network()
        );
    }

    function _depositSpanStake(
        address _vault,
        address _referee
    )
        internal
    {
        address usd = IWtnMigrationVault(_vault).USD_TOKEN();

        deal(
            usd,
            _referee,
            SPAN_STAKE
        );

        vm.startPrank(
            _referee
        );

        (
            bool approved,
        ) = usd.call(
            abi.encodeWithSelector(
                IERC20.approve.selector,
                _vault,
                SPAN_STAKE
            )
        );

        assertTrue(
            approved,
            "approve"
        );

        ReferralFacet(_vault).depositWithReferral(
            SPAN_STAKE,
            SPAN_REFERRER
        );

        vm.stopPrank();

        assertEq(
            previous.referrerOf(_referee),
            SPAN_REFERRER,
            "staged on the live registry"
        );

        rehearsal.addImportUser(
            _referee
        );
    }

    function test_cutover_transferInsideTheSpan_isRefused()
        public
    {
        if (spanVault == address(0)) {
            return;
        }

        assertEq(
            IERC20(spanVault).balanceOf(SPAN_SINK),
            SPAN_STAKE,
            "only the transfer after the re-arm arrived"
        );

        assertGe(
            IERC20(spanVault).balanceOf(SPAN_REFEREE),
            SPAN_STAKE,
            "the shares stayed in the span"
        );

        assertEq(
            CohortRecorderFacet(spanVault).getTrackedContribution(SPAN_REFEREE),
            SPAN_STAKE,
            "tracked"
        );

        assertEq(
            CohortRecorderFacet(spanVault).getTrackedContribution(LATE_REFEREE),
            0,
            "a transfer after the re-arm is synced by the unpause phase"
        );
    }

    function _openVault()
        internal
        view
        returns (address)
    {
        for (uint256 i; i < vaults.length; ++i) {
            if (pausedBefore[i] == false) {
                return vaults[i];
            }
        }

        return address(0);
    }

    function _buildUpline(
        address _vault,
        address _bottom,
        uint256 _depth
    )
        internal
    {
        address lower = _bottom;

        for (uint256 i; i < _depth; ++i) {

            address upper = address(
                uint160(0x9100000 + i)
            );

            vm.prank(
                _vault
            );

            ReferralRegistryV2RecordFacet(address(successor)).assignReferrer(
                lower,
                upper
            );

            lower = upper;
        }
    }

    function test_cutover_everyListedRecordEqualsTheLiveRegistry()
        public
    {
        assertGt(
            users.length,
            0,
            "no recorded users"
        );

        uint256 pairs;

        for (uint256 i; i < users.length; ++i) {

            address user = users[i];

            assertEq(
                successor.referrerOf(user),
                previous.referrerOf(user),
                "referrer"
            );

            assertEq(
                successor.referrerKey(user),
                previous.referrerKey(user),
                "key"
            );

            assertEq(
                successor.payoutAddress(user),
                previous.payoutAddress(user),
                "payout"
            );

            assertEq(
                successor.payoutStamp(user),
                previous.payoutStamp(user),
                "stamp"
            );

            if (previous.referrerOf(user) != address(0)) {
                ++pairs;
            }

            for (uint256 j; j < vaults.length; ++j) {

                assertEq(
                    successor.effectiveReferrerOf(user, vaults[j]),
                    previous.effectiveReferrerOf(user, vaults[j]),
                    "effective referrer"
                );

                if (CohortRecorderFacet(vaults[j]).getAttributedContribution(user) > 0) {
                    assertTrue(
                        successor.effectiveReferrerOf(user, vaults[j]) != address(0),
                        "credited stake without a referrer"
                    );
                }
            }
        }

        emit log_named_uint(
            "listed addresses",
            users.length
        );

        emit log_named_uint(
            "addresses holding a referrer",
            pairs
        );
    }

    function test_cutover_vaultsPointAtSuccessorInTheirOldState()
        public
        view
    {
        for (uint256 i; i < vaults.length; ++i) {

            assertEq(
                AdminFacet(vaults[i]).getReferralRegistry(),
                address(successor),
                "pointer"
            );

            assertEq(
                CohortRecorderFacet(vaults[i]).getCohortSyncEnabled(),
                armedBefore[i],
                "arming"
            );

            assertEq(
                IWtnMigrationVault(vaults[i]).paused(),
                pausedBefore[i],
                "pause"
            );

            assertTrue(
                successor.allowedVault(vaults[i]),
                "allowed"
            );
        }

        assertEq(
            successor.master(),
            master,
            "master"
        );

        assertEq(
            successor.LOCAL_CHAIN_RANK(),
            previous.LOCAL_CHAIN_RANK(),
            "rank"
        );

        assertEq(
            successor.ccipRouter(),
            previous.ccipRouter(),
            "router"
        );

        assertEq(
            successor.payoutHub(),
            previous.payoutHub(),
            "payout hub"
        );

        assertEq(
            successor.payoutHubChainSelector(),
            previous.payoutHubChainSelector(),
            "payout hub selector"
        );

        assertEq(
            successor.maxSyncRank(),
            previous.maxSyncRank(),
            "sync rank"
        );

        assertEq(
            successor.seedsLatched(),
            previous.seedsLatched(),
            "seed latch"
        );

        assertEq(
            successor.correctionsLatched(),
            previous.correctionsLatched(),
            "correction latch"
        );

        assertEq(
            ReferralRegistryV2AdminView(address(successor)).trackedVaultCount(),
            previous.trackedVaultCount(),
            "tracked vaults"
        );

        assertTrue(
            successor.syncInitialized(),
            "finalized"
        );

        assertEq(
            successor.syncGasLimit(),
            800_000,
            "sync gas"
        );
    }

    function test_cutover_importIsClosedForGood()
        public
    {
        vm.expectRevert(
            ReferralRegistryV2Declarations.ImportClosed.selector
        );

        ReferralRegistryV2RecordFacet(address(successor)).importRecords(
            users
        );

        vm.warp(
            block.timestamp + 365 days
        );

        vm.expectRevert(
            ReferralRegistryV2Declarations.ImportClosed.selector
        );

        ReferralRegistryV2RecordFacet(address(successor)).importRecords(
            users
        );
    }

    function test_cutover_secondRunIsRefused()
        public
    {
        vm.expectRevert(
            bytes("MigrateReferralRegistry: the successor is already finalized")
        );

        rehearsal.swap();
    }

    function test_afterCutover_referralDepositUnderDeepUpline_creditsAndClamps()
        public
    {
        address vault = _openVault();

        if (vault == address(0)) {
            return;
        }

        address referee = address(0xAA5501);

        address referrer = address(0xBB5501);

        _buildUpline(
            vault,
            referrer,
            400
        );

        address usd = IWtnMigrationVault(vault).USD_TOKEN();

        uint256 amount = 5_000 * 1e6;

        deal(
            usd,
            referee,
            amount
        );

        vm.startPrank(
            referee
        );

        (
            bool approved,
        ) = usd.call(
            abi.encodeWithSelector(
                IERC20.approve.selector,
                vault,
                amount
            )
        );

        assertTrue(
            approved,
            "approve"
        );

        vm.cool(
            address(successor)
        );

        ReferralFacet(vault).depositWithReferral(
            amount,
            referrer
        );

        vm.stopPrank();

        assertEq(
            successor.referrerOf(referee),
            referrer,
            "assigned on the successor"
        );

        assertEq(
            previous.referrerOf(referee),
            address(0),
            "the live registry is no longer written"
        );

        assertEq(
            CohortRecorderFacet(vault).getAttributedContribution(referee),
            amount,
            "credited"
        );

        uint256 scoreBefore = CohortRecorderFacet(vault).getCohortScore(
            referrer
        );

        assertEq(
            scoreBefore,
            amount,
            "book"
        );

        vm.prank(
            referee
        );

        IERC20(vault).transfer(
            address(0xCC5501),
            amount
        );

        CohortRecorderFacet(vault).syncReferee(
            referee
        );

        assertEq(
            CohortRecorderFacet(vault).getCohortScore(referrer),
            0,
            "clamped through the successor"
        );
    }

    function test_afterCutover_registrySyncUnderDeepUpline_fitsItsGasBudget()
        public
    {
        address vault = vaults[0];

        address referrer = address(0xBB5502);

        address user = address(0xAA5502);

        _buildUpline(
            vault,
            referrer,
            400
        );

        vm.startPrank(
            master
        );

        ReferralRegistryV2AdminView(address(successor)).proposeSyncPeer(
            FAKE_PEER_SELECTOR,
            FAKE_PEER
        );

        vm.warp(
            block.timestamp + 3 days
        );

        ReferralRegistryV2AdminView(address(successor)).executeSyncPeerChange(
            FAKE_PEER_SELECTOR
        );

        vm.stopPrank();

        Client.Any2EVMMessage memory message = Client.Any2EVMMessage({
            messageId: bytes32(uint256(0xF0F0)),
            sourceChainSelector: FAKE_PEER_SELECTOR,
            sender: abi.encode(FAKE_PEER),
            data: abi.encode(
                uint256(1),
                user,
                referrer,
                block.timestamp - 1 days,
                uint256(1)
            ),
            destTokenAmounts: new Client.EVMTokenAmount[](0)
        });

        vm.cool(
            address(successor)
        );

        vm.prank(
            successor.ccipRouter()
        );

        ReferralRegistryV2SyncFacet(address(successor)).ccipReceive{gas: 300_000}(
            message
        );

        assertEq(
            successor.referrerOf(user),
            referrer,
            "adopted inside the sync budget"
        );
    }
}

interface ReferralRegistryV2AdminView {

    function trackedVaultCount()
        external
        view
        returns (uint256);

    function proposeSyncPeer(
        uint64 _chainSelector,
        address _peer
    )
        external;

    function executeSyncPeerChange(
        uint64 _chainSelector
    )
        external;
}

contract ReferralRegistryMigrationMainnetForkTest is ReferralRegistryMigrationForkBase {

    function _network()
        internal
        pure
        override
        returns (string memory)
    {
        return "mainnet";
    }
}

contract ReferralRegistryMigrationBaseForkTest is ReferralRegistryMigrationForkBase {

    function _network()
        internal
        pure
        override
        returns (string memory)
    {
        return "base";
    }
}

contract ReferralRegistryMigrationArbitrumForkTest is ReferralRegistryMigrationForkBase {

    function _network()
        internal
        pure
        override
        returns (string memory)
    {
        return "arbitrum";
    }
}

contract ReferralRegistryMigrationRobinhoodForkTest is ReferralRegistryMigrationForkBase {

    function _network()
        internal
        pure
        override
        returns (string memory)
    {
        return "robinhood";
    }
}
