// SPDX-License-Identifier: UNLICENSED
pragma solidity =0.8.36;

import "forge-std/console2.sol";
import {VmSafe} from "forge-std/Vm.sol";

import {VaultConfig} from "../vault/VaultConfig.sol";
import {ReferralRegistryV2Selectors} from "./ReferralRegistryV2Selectors.sol";

import {ReferralRegistry} from "../../src/registry/ReferralRegistry.sol";
import {ReferralRegistryV2} from "../../src/registry/pending/ReferralRegistryV2.sol";
import {ReferralRegistryV2AdminFacet} from "../../src/registry/pending/ReferralRegistryV2AdminFacet.sol";
import {ReferralRegistryV2RecordFacet} from "../../src/registry/pending/ReferralRegistryV2RecordFacet.sol";
import {AdminFacet} from "../../src/diamond/vault/facets/AdminFacet.sol";
import {CohortRecorderFacet} from "../../src/diamond/vault/facets/CohortRecorderFacet.sol";

interface IPausedVault {

    function paused()
        external
        view
        returns (bool);

    function balanceOf(
        address _account
    )
        external
        view
        returns (uint256);
}

/// @notice Moves one chain from its {ReferralRegistry} to the {ReferralRegistryV2} diamond.
/// One successor per CHAIN, serving every vault the predecessor serves. Every phase reads the
/// chain from --rpc-url and is idempotent where the registry allows it.
///
/// Phases (the same key is master of the registries and of the vaults on every chain):
///   `deploy()`          : deploys the five facets and the diamond with the predecessor of
///                         `config/registry.<network>.json`, tracks every vault of the chain the
///                         predecessor ever allowed and leaves a vault the predecessor has
///                         revoked revoked, copies the router, the quarantine flags, the sync
///                         rank ceiling and the payout hub route, sets the sync gas limit to the
///                         measured worst case budget, and records the address in
///                         `config/registry-successor.<network>.json`. The import is open from
///                         here on and every record lane of the successor reverts until
///                         `finish()` closes it.
///   `wirePeers()`       : peers the successor with the recorded successor of every network
///                         the predecessor has an enabled sync peer on, so the new mesh has
///                         the lanes of the old one and no other (instant while the setup is
///                         open). Run on every chain once all successors are deployed.
///   `proposePointers()` : queues the successor on the three day registry pointer lane of every
///                         vault of the chain.
///   `importRecords()`   : copies the users of `config/registry-import.<network>.json` from the
///                         predecessor. Permissionless and repeatable; run it after `deploy()`
///                         and again whenever the list grew. Every phase that reads the list
///                         first runs `script/registry/build_registry_import.py` for the
///                         network, which scans the predecessor's event log up to the head
///                         of its log source and rewrites the file. The list ends a
///                         confirmation margin below that head, so a log the source serves
///                         late is read by the next scan. A scan that fails stops the run
///                         before anything is sent.
///   `pauseVaults()`     : pauses every vault of the chain that is open and records which ones
///                         it paused in `config/registry-pause.<network>.json`, so a vault
///                         that was paused before stays paused at the end. The record names
///                         the successor, as the swap record does, and a record written for
///                         another successor counts as absent. Run it on EVERY
///                         chain first, then wait until every bridge message already sent has
///                         landed: a vault's bridge receive ignores the pause, so those
///                         arrivals are credited as usual while the vaults are still armed.
///   `swap()`            : three days after `proposePointers()`, with every peer of the
///                         predecessor wired on the successor and every vault of the chain
///                         paused. Drains the vault's pending transfer clamp, disarms each
///                         armed vault and
///                         executes its pointer, then removes the predecessor's sync peers.
///                         Once these transactions are mined no vault and no sync message
///                         writes a record on the predecessor: its vaults are gone, its sync
///                         is off, and every record lane of the successor reverts while the
///                         import is open. An owner can still write a payout designation on
///                         the predecessor, so every interface must point at the successor
///                         from the swap on. A run that stopped half way is repeated as it
///                         is; a vault that is disarmed while still on the predecessor stops
///                         the run.
///   `sealSwap()`        : read-only, run without --broadcast once every swap transaction
///                         is mined. Checks on the chain that every vault points at the
///                         successor and that the predecessor has no sync peer left, then
///                         records the chain's head in `config/registry-swap.<network>.json`.
///                         The head is asked from the node (`eth_blockNumber`), the same
///                         number the list builder writes: on Arbitrum the block number a
///                         contract reads is the L1 block and would compare as always older.
///   `finish()`          : scans the whole log again, from the predecessor's first block,
///                         and refuses a list that ends before the sealed block. This is
///                         what makes the copy complete: the predecessor is frozen, so a
///                         list that ends past the freeze names every user a vault or a
///                         sync ever wrote. Imports the list. A run that finds a referrer,
///                         a key or a flip marker of the successor behind the predecessor
///                         stops there, and the next run finalizes: the import is closed
///                         only once those records are mined, never in the broadcast that
///                         writes them. That run checks every listed user and every flip
///                         marker against the predecessor, finalizes the successor (which
///                         closes the import for good and takes over the predecessor's
///                         latches), re-arms every disarmed vault and then syncs every
///                         listed user whose tracked stake is above its balance on a vault.
///                         The vaults stay paused. A run that stopped half way is repeated
///                         as it is: a finalized successor skips the import and the run
///                         only re-arms and syncs.
///   `unpauseVaults()`   : reopens the vaults `pauseVaults()` paused and empties the pause
///                         record. Refuses while a vault of the chain is not re-armed on the
///                         successor. Before it reopens a vault it syncs every listed user
///                         who holds less than its tracked stake: `finish()` picks the users
///                         it syncs when it is simulated, so a transfer that lands before
///                         the re-arm is mined is clamped here. A transfer on the armed
///                         vault leaves the sender behind its balance only until the next
///                         call on the vault, so such a user never stops the reopening. Run
///                         it on every chain only after EVERY chain has finished, so no
///                         vault can send a bridge towards a chain that is still between
///                         its swap and its finish; the script cannot see the other chains.
///   `status()`          : read-only comparison of the successor with the predecessor. Run it
///                         against the chain after `finish()`; the check inside `finish()`
///                         proves the simulation only.
///
/// Between `swap()` and `finish()` the vaults of the chain are disarmed. A bridge or a move
/// that arrives in that span drops the book it carries, which the sending vault has already
/// taken out of the referrer's book, and a deposit would earn its referrer nothing. The pause
/// of every vault on every chain closes both: nothing is deposited, moved or bridged while any
/// chain is in its span. `swap()` and `finish()` refuse a chain with an open vault; that the
/// other chains are paused and that the messages in flight have landed is the operator's check.
/// A pause also lengthens the flush grace of the vault by its own length once it reopens.
///
/// A pause does not stop a plain share transfer, and a disarmed vault clamps nobody. The disarm
/// block (`script/diamond/UpgradeCohortHookDisarmBlock.s.sol`) closes that and must be executed
/// on every vault of the chain before `swap()`: with it a transfer, a queue join, a bridge out
/// and a move out revert `CohortSyncDisabled` in the span, and a queue leave only returns shares.
/// A transfer that lands after the re-arm is clamped by the vault itself; `finish()` and
/// `unpauseVaults()` sync every listed user who holds less than its tracked stake before the
/// vaults reopen. The span itself counts no time in any book, so a clamp right at the re-arm is
/// exact. Every user with a referrer is on the list, because the list names every address a
/// registry event other than a late payout event ever named.
///
/// A sync message in flight at the swap is refused by the predecessor (its peers are gone) and
/// by the successor (the sender is not its peer). Once every chain has finished, broadcast
/// every pair again from each successor so the new mesh holds what the old one was carrying.
///
/// The hub accepts payout designations from a spoke registry only after the hub's master
/// registers the successor as a designation source through the hub's three day lever lane;
/// that step belongs to the hub and is queued alongside `proposePointers()`.
///
///   forge script script/registry/MigrateReferralRegistry.s.sol --sig "deploy()" --rpc-url mainnet --broadcast --verify
/// repeated per chain. `deploy()` runs with --verify, so the diamond and its five facets are
/// verified on the explorer in the run that deploys them (on robinhood add
/// `--verifier blockscout --verifier-url https://robinhoodchain.blockscout.com/api`). The other
/// phases deploy nothing. Broadcast only after the fork rehearsal on every chain.
contract MigrateReferralRegistry is VaultConfig {

    uint256 internal constant IMPORT_BATCH = 40;

    /// @dev The gas a sync or payout push message asks for on arrival. A delivery that
    /// dissolves a mutual pair and flips a user marks every tracked vault twice: measured at
    /// about 502,000 gas with the full eight tracked vaults, above the registry's 300,000
    /// default, so every successor asks for more than the worst case.
    uint64 internal constant SUCCESSOR_SYNC_GAS = 800_000;

    // ---- phases ----

    function deploy()
        external
    {
        string memory network = _networkName();

        ReferralRegistry previous = ReferralRegistry(
            _loadRegistry(
                network
            )
        );

        require(
            address(previous).code.length > 0,
            "MigrateReferralRegistry: no predecessor on this chain"
        );

        require(
            _successorOf(network) == address(0),
            "MigrateReferralRegistry: successor already recorded for this chain"
        );

        address master = previous.master();

        _begin(
            master
        );

        ReferralRegistryV2 successor = ReferralRegistryV2Selectors._deploy(
            master,
            previous.LOCAL_CHAIN_RANK(),
            address(previous)
        );

        ReferralRegistryV2AdminFacet admin = ReferralRegistryV2AdminFacet(
            address(successor)
        );

        address[] memory vaults = _vaultsOf(
            network
        );

        for (uint256 i; i < vaults.length; ++i) {

            require(
                previous.everAllowedVault(vaults[i]),
                "MigrateReferralRegistry: a recorded vault was never allowed on the predecessor"
            );

            admin.setAllowedVault(
                vaults[i],
                true
            );

            if (previous.allowedVault(vaults[i]) == false) {
                admin.setAllowedVault(
                    vaults[i],
                    false
                );
            }
        }

        _copyQuarantine(
            previous,
            admin,
            network
        );

        require(
            admin.trackedVaultCount() == previous.trackedVaultCount(),
            "MigrateReferralRegistry: the vault records do not cover every vault the predecessor tracks"
        );

        admin.setCcipRouter(
            previous.ccipRouter()
        );

        uint64 syncGas = previous.syncGasLimit();

        admin.setSyncGasLimit(
            syncGas > SUCCESSOR_SYNC_GAS
                ? syncGas
                : SUCCESSOR_SYNC_GAS
        );

        if (previous.maxSyncRank() > successor.maxSyncRank()) {
            admin.raiseMaxSyncRank(
                previous.maxSyncRank()
            );
        }

        if (previous.payoutHub() != address(0)) {

            admin.proposePayoutHub(
                previous.payoutHub(),
                previous.payoutHubChainSelector()
            );

            admin.executePayoutHubChange();
        }

        _end();

        if (_recording() == false) {

            console2.log(
                "dry run, the successor is not recorded"
            );

            return;
        }

        _recordSuccessor(
            network,
            address(successor)
        );

        console2.log(
            "successor registry",
            address(successor)
        );
    }

    function wirePeers()
        external
    {
        string memory network = _networkName();

        ReferralRegistryV2 successor = _requireSuccessor(
            network
        );

        string[] memory networks = _rankedNetworks();

        ReferralRegistry previous = ReferralRegistry(
            successor.PREVIOUS_REGISTRY()
        );

        _begin(
            successor.master()
        );

        for (uint256 i; i < networks.length; ++i) {

            if (_sameString(networks[i], network)) {
                continue;
            }

            address peer = _successorOf(
                networks[i]
            );

            if (peer == address(0)) {
                continue;
            }

            uint64 selector = _loadCcipChainSelector(
                networks[i]
            );

            if (previous.syncPeerQuarantined(selector) == true) {
                continue;
            }

            if (previous.syncPeerEnabled(selector) == false) {
                continue;
            }

            if (successor.syncPeer(selector) == peer) {
                continue;
            }

            ReferralRegistryV2AdminFacet(address(successor)).proposeSyncPeer(
                selector,
                peer
            );

            ReferralRegistryV2AdminFacet(address(successor)).executeSyncPeerChange(
                selector
            );
        }

        _end();
    }

    function proposePointers()
        external
    {
        string memory network = _networkName();

        ReferralRegistryV2 successor = _requireSuccessor(
            network
        );

        address[] memory vaults = _vaultsOf(
            network
        );

        _begin(
            successor.master()
        );

        for (uint256 i; i < vaults.length; ++i) {

            if (AdminFacet(vaults[i]).getReferralRegistry() == address(successor)) {
                continue;
            }

            AdminFacet(vaults[i]).proposeReferralRegistry(
                address(successor)
            );
        }

        _end();
    }

    function importRecords()
        external
    {
        string memory network = _networkName();

        ReferralRegistryV2 successor = _requireSuccessor(
            network
        );

        _fetchImportList(
            network,
            false
        );

        _begin(
            successor.master()
        );

        _importAll(
            successor,
            _importUsers(
                network
            )
        );

        _end();
    }

    function pauseVaults()
        external
    {
        string memory network = _networkName();

        ReferralRegistryV2 successor = _requireSuccessor(
            network
        );

        address[] memory vaults = _vaultsOf(
            network
        );

        address[] memory already = _pausedByScript(
            network
        );

        address[] memory paused = new address[](
            already.length + vaults.length
        );

        uint256 count = already.length;

        for (uint256 i; i < count; ++i) {
            paused[i] = already[i];
        }

        _begin(
            successor.master()
        );

        for (uint256 i; i < vaults.length; ++i) {

            if (IPausedVault(vaults[i]).paused() == true) {
                continue;
            }

            AdminFacet(vaults[i]).pauseDeposits();

            if (_holds(paused, count, vaults[i]) == true) {
                continue;
            }

            paused[count] = vaults[i];

            ++count;
        }

        _end();

        if (_recording() == false) {

            console2.log(
                "dry run, the pause record is not written"
            );

            return;
        }

        address[] memory recorded = new address[](
            count
        );

        for (uint256 i; i < count; ++i) {
            recorded[i] = paused[i];
        }

        _recordPausedByScript(
            network,
            recorded
        );

        console2.log(
            "vaults paused by this script on this chain",
            count
        );
    }

    function unpauseVaults()
        external
    {
        string memory network = _networkName();

        ReferralRegistryV2 successor = _requireSuccessor(
            network
        );

        require(
            successor.syncInitialized() == true,
            "MigrateReferralRegistry: run finish() first, the successor is not finalized"
        );

        address[] memory vaults = _vaultsOf(
            network
        );

        for (uint256 i; i < vaults.length; ++i) {
            require(
                AdminFacet(vaults[i]).getReferralRegistry() == address(successor)
                    && CohortRecorderFacet(vaults[i]).getCohortSyncEnabled() == true,
                "MigrateReferralRegistry: a vault is not re-armed on the successor, run finish() again"
            );
        }

        _fetchImportList(
            network,
            false
        );

        address[] memory paused = _pausedByScript(
            network
        );

        _begin(
            successor.master()
        );

        _rearmAndSync(
            vaults,
            _importUsers(
                network
            )
        );

        for (uint256 i; i < paused.length; ++i) {

            if (IPausedVault(paused[i]).paused() == false) {
                continue;
            }

            AdminFacet(paused[i]).unpauseDeposits();

            console2.log(
                "reopened",
                paused[i]
            );
        }

        _end();

        if (_recording() == false) {
            return;
        }

        _recordPausedByScript(
            network,
            new address[](0)
        );
    }

    function swap()
        external
    {
        string memory network = _networkName();

        ReferralRegistryV2 successor = _requireSuccessor(
            network
        );

        address[] memory vaults = _vaultsOf(
            network
        );

        require(
            successor.syncInitialized() == false,
            "MigrateReferralRegistry: the successor is already finalized"
        );

        ReferralRegistry previous = ReferralRegistry(
            successor.PREVIOUS_REGISTRY()
        );

        _requirePeersWired(
            previous,
            successor,
            network
        );

        _requireVaultsPaused(
            vaults
        );

        _begin(
            successor.master()
        );

        for (uint256 i; i < vaults.length; ++i) {

            if (AdminFacet(vaults[i]).getReferralRegistry() == address(successor)) {
                continue;
            }

            require(
                CohortRecorderFacet(vaults[i]).getCohortSyncEnabled(),
                "MigrateReferralRegistry: a vault still on the predecessor is disarmed, move it by hand"
            );

            CohortRecorderFacet(vaults[i]).syncReferee(
                successor.master()
            );

            AdminFacet(vaults[i]).setCohortSyncEnabled(
                false
            );

            AdminFacet(vaults[i]).executeReferralRegistryChange();

            require(
                AdminFacet(vaults[i]).getReferralRegistry() == address(successor),
                "MigrateReferralRegistry: a vault pointer did not move to the successor"
            );
        }

        _freezePredecessorSync(
            previous,
            network
        );

        _end();

        console2.log(
            "swap sent, run sealSwap() once every transaction is mined"
        );
    }

    function sealSwap()
        external
    {
        string memory network = _networkName();

        ReferralRegistryV2 successor = _requireSuccessor(
            network
        );

        address[] memory vaults = _vaultsOf(
            network
        );

        for (uint256 i; i < vaults.length; ++i) {
            require(
                AdminFacet(vaults[i]).getReferralRegistry() == address(successor),
                "MigrateReferralRegistry: run swap() first, a vault is still on the predecessor"
            );
        }

        _requirePredecessorSyncFrozen(
            ReferralRegistry(
                successor.PREVIOUS_REGISTRY()
            ),
            network
        );

        uint256 head = _chainHead();

        _recordSwapBlock(
            network,
            head
        );

        console2.log(
            "swap sealed at block, rebuild the import list past it",
            head
        );
    }

    function finish()
        external
    {
        string memory network = _networkName();

        ReferralRegistryV2 successor = _requireSuccessor(
            network
        );

        address[] memory vaults = _vaultsOf(
            network
        );

        for (uint256 i; i < vaults.length; ++i) {
            require(
                AdminFacet(vaults[i]).getReferralRegistry() == address(successor),
                "MigrateReferralRegistry: run swap() first, a vault is still on the predecessor"
            );
        }

        _requireVaultsPaused(
            vaults
        );

        uint256 swapBlock = _swapBlockOf(
            network
        );

        _fetchImportList(
            network,
            true
        );

        require(
            swapBlock != 0 && _importToBlock(network) >= swapBlock,
            "MigrateReferralRegistry: the import list does not reach the sealed swap block, run sealSwap() or wait for the confirmation margin"
        );

        address[] memory users = _importUsers(
            network
        );

        bool mirrored = _referrersMirror(
            successor,
            vaults,
            users
        );

        _begin(
            successor.master()
        );

        if (successor.syncInitialized() == false) {

            _importAll(
                successor,
                users
            );

            if (mirrored == false) {

                _end();

                console2.log(
                    "records imported, run finish() again once they are mined"
                );

                return;
            }

            _requireMirror(
                successor,
                vaults,
                users
            );

            ReferralRegistryV2AdminFacet(address(successor)).finalizeSyncSetup();
        }

        _rearmAndSync(
            vaults,
            users
        );

        _end();
    }

    function status()
        external
    {
        string memory network = _networkName();

        ReferralRegistryV2 successor = _requireSuccessor(
            network
        );

        _fetchImportList(
            network,
            false
        );

        _requireMirror(
            successor,
            _vaultsOf(
                network
            ),
            _importUsers(
                network
            )
        );

        console2.log(
            "successor mirrors the predecessor for every listed user",
            address(successor)
        );

        console2.log(
            "import closed",
            successor.syncInitialized()
        );
    }

    // ---- shared steps ----

    function _copyQuarantine(
        ReferralRegistry _previous,
        ReferralRegistryV2AdminFacet _admin,
        string memory _network
    )
        internal
    {
        string[] memory networks = _rankedNetworks();

        for (uint256 i; i < networks.length; ++i) {

            if (_sameString(networks[i], _network)) {
                continue;
            }

            uint64 selector = _loadCcipChainSelector(
                networks[i]
            );

            if (_previous.syncPeerQuarantined(selector) == false) {
                continue;
            }

            _admin.removeSyncPeer(
                selector
            );
        }
    }

    function _requirePeersWired(
        ReferralRegistry _previous,
        ReferralRegistryV2 _successor,
        string memory _network
    )
        internal
        view
    {
        string[] memory networks = _rankedNetworks();

        for (uint256 i; i < networks.length; ++i) {

            if (_sameString(networks[i], _network)) {
                continue;
            }

            uint64 selector = _loadCcipChainSelector(
                networks[i]
            );

            if (_previous.syncPeerEnabled(selector) == false) {
                continue;
            }

            require(
                _successor.syncPeerEnabled(selector),
                "MigrateReferralRegistry: a sync peer of the predecessor is not wired on the successor"
            );
        }
    }

    function _freezePredecessorSync(
        ReferralRegistry _previous,
        string memory _network
    )
        internal
    {
        string[] memory networks = _rankedNetworks();

        for (uint256 i; i < networks.length; ++i) {

            if (_sameString(networks[i], _network)) {
                continue;
            }

            uint64 selector = _loadCcipChainSelector(
                networks[i]
            );

            if (_previous.syncPeerEnabled(selector) == false) {
                continue;
            }

            _previous.removeSyncPeer(
                selector
            );
        }
    }

    function _rearmAndSync(
        address[] memory _vaults,
        address[] memory _users
    )
        internal
    {
        for (uint256 i; i < _vaults.length; ++i) {

            if (CohortRecorderFacet(_vaults[i]).getCohortSyncEnabled() == false) {
                AdminFacet(_vaults[i]).setCohortSyncEnabled(
                    true
                );
            }

            for (uint256 j; j < _users.length; ++j) {

                uint256 tracked = CohortRecorderFacet(_vaults[i]).getTrackedContribution(
                    _users[j]
                );

                if (tracked <= IPausedVault(_vaults[i]).balanceOf(_users[j])) {
                    continue;
                }

                CohortRecorderFacet(_vaults[i]).syncReferee(
                    _users[j]
                );
            }
        }
    }

    function _holds(
        address[] memory _list,
        uint256 _count,
        address _entry
    )
        internal
        pure
        returns (bool)
    {
        for (uint256 i; i < _count; ++i) {
            if (_list[i] == _entry) {
                return true;
            }
        }

        return false;
    }

    function _requireVaultsPaused(
        address[] memory _vaults
    )
        internal
        view
    {
        for (uint256 i; i < _vaults.length; ++i) {
            require(
                IPausedVault(_vaults[i]).paused() == true,
                "MigrateReferralRegistry: a vault of this chain is open, run pauseVaults() on every chain first"
            );
        }
    }

    function _requirePredecessorSyncFrozen(
        ReferralRegistry _previous,
        string memory _network
    )
        internal
        view
    {
        string[] memory networks = _rankedNetworks();

        for (uint256 i; i < networks.length; ++i) {

            if (_sameString(networks[i], _network)) {
                continue;
            }

            uint64 selector = _loadCcipChainSelector(
                networks[i]
            );

            require(
                _previous.syncPeerEnabled(selector) == false,
                "MigrateReferralRegistry: the predecessor still has a sync peer, run swap() again"
            );
        }
    }

    function _importAll(
        ReferralRegistryV2 _successor,
        address[] memory _users
    )
        internal
    {
        uint256 cursor;

        while (cursor < _users.length) {

            uint256 size = _users.length
                - cursor;

            if (size > IMPORT_BATCH) {
                size = IMPORT_BATCH;
            }

            address[] memory batch = new address[](
                size
            );

            for (uint256 i; i < size; ++i) {
                batch[i] = _users[cursor + i];
            }

            ReferralRegistryV2RecordFacet(address(_successor)).importRecords(
                batch
            );

            cursor += size;
        }
    }

    function _requireMirror(
        ReferralRegistryV2 _successor,
        address[] memory _vaults,
        address[] memory _users
    )
        internal
        view
    {
        ReferralRegistry previous = ReferralRegistry(
            _successor.PREVIOUS_REGISTRY()
        );

        for (uint256 i; i < _users.length; ++i) {

            address user = _users[i];

            require(
                _successor.referrerOf(user) == previous.referrerOf(user)
                    && _successor.referrerKey(user) == previous.referrerKey(user)
                    && _successor.payoutAddress(user) == previous.payoutAddress(user)
                    && _successor.payoutStamp(user) == previous.payoutStamp(user),
                "MigrateReferralRegistry: a record differs from the predecessor"
            );

            for (uint256 j; j < _vaults.length; ++j) {
                require(
                    _successor.pendingFlip(_vaults[j], user) == previous.pendingFlip(_vaults[j], user),
                    "MigrateReferralRegistry: a flip marker differs from the predecessor"
                );
            }
        }
    }

    function _referrersMirror(
        ReferralRegistryV2 _successor,
        address[] memory _vaults,
        address[] memory _users
    )
        internal
        view
        returns (bool)
    {
        ReferralRegistry previous = ReferralRegistry(
            _successor.PREVIOUS_REGISTRY()
        );

        for (uint256 i; i < _users.length; ++i) {

            address user = _users[i];

            if (
                _successor.referrerOf(user) != previous.referrerOf(user)
                    || _successor.referrerKey(user) != previous.referrerKey(user)
            ) {
                return false;
            }

            for (uint256 j; j < _vaults.length; ++j) {
                if (_successor.pendingFlip(_vaults[j], user) != previous.pendingFlip(_vaults[j], user)) {
                    return false;
                }
            }
        }

        return true;
    }

    function _requireSuccessor(
        string memory _network
    )
        internal
        returns (ReferralRegistryV2 successor)
    {
        address recorded = _successorOf(
            _network
        );

        require(
            recorded != address(0) && recorded.code.length > 0,
            "MigrateReferralRegistry: no successor recorded for this chain"
        );

        successor = ReferralRegistryV2(
            payable(recorded)
        );
    }

    function _vaultsOf(
        string memory _network
    )
        internal
        returns (address[] memory vaults)
    {
        string[4] memory products = [
            "usdc",
            "usdt",
            "usdg",
            "wsnusdc"
        ];

        uint256 count;

        address[] memory found = new address[](
            products.length
        );

        for (uint256 i; i < products.length; ++i) {

            if (vm.exists(_vaultConfigPath(products[i], _network)) == false) {
                continue;
            }

            found[count] = _loadVaultDiamond(
                products[i],
                _network
            );

            ++count;
        }

        vaults = new address[](
            count
        );

        for (uint256 i; i < count; ++i) {
            vaults[i] = found[i];
        }
    }

    function _rankedNetworks()
        internal
        pure
        returns (string[] memory networks)
    {
        networks = new string[](4);

        networks[0] = "mainnet";
        networks[1] = "base";
        networks[2] = "arbitrum";
        networks[3] = "robinhood";
    }

    // ---- seams the fork rehearsal overrides ----

    function _recording()
        internal
        view
        virtual
        returns (bool)
    {
        return vm.isContext(
            VmSafe.ForgeContext.ScriptBroadcast
        )
            || vm.isContext(
                VmSafe.ForgeContext.ScriptResume
            );
    }

    function _chainHead()
        internal
        virtual
        returns (uint256 head)
    {
        bytes memory raw = vm.rpc(
            "eth_blockNumber",
            "[]"
        );

        for (uint256 i; i < raw.length; ++i) {
            head = (head << 8)
                | uint8(raw[i]);
        }
    }

    function _fetchImportList(
        string memory _network,
        bool _full
    )
        internal
        virtual
    {
        string[] memory command = new string[](
            _full == true
                ? 4
                : 3
        );

        command[0] = "python3";
        command[1] = "script/registry/build_registry_import.py";
        command[2] = _network;

        if (_full == true) {
            command[3] = "--full";
        }

        VmSafe.FfiResult memory result = vm.tryFfi(
            command
        );

        require(
            result.exitCode == 0,
            string.concat(
                "MigrateReferralRegistry: the import list could not be fetched. ",
                string(
                    result.stdout
                )
            )
        );

        console2.log(
            string(
                result.stdout
            )
        );
    }

    function _begin(
        address
    )
        internal
        virtual
    {
        vm.startBroadcast(
            vm.envUint(
                "PRIVATE_KEY"
            )
        );
    }

    function _end()
        internal
        virtual
    {
        vm.stopBroadcast();
    }

    function _successorPath(
        string memory _network
    )
        internal
        pure
        returns (string memory)
    {
        return string.concat(
            "config/registry-successor.",
            _network,
            ".json"
        );
    }

    function _successorOf(
        string memory _network
    )
        internal
        virtual
        returns (address)
    {
        if (vm.exists(_successorPath(_network)) == false) {
            return address(0);
        }

        return vm.parseJsonAddress(
            vm.readFile(
                _successorPath(
                    _network
                )
            ),
            ".registry"
        );
    }

    function _recordSuccessor(
        string memory _network,
        address _successor
    )
        internal
        virtual
    {
        vm.writeJson(
            vm.serializeAddress(
                "successor",
                "registry",
                _successor
            ),
            _successorPath(
                _network
            )
        );
    }

    function _pausePath(
        string memory _network
    )
        internal
        pure
        returns (string memory)
    {
        return string.concat(
            "config/registry-pause.",
            _network,
            ".json"
        );
    }

    function _recordPausedByScript(
        string memory _network,
        address[] memory _vaults
    )
        internal
        virtual
    {
        vm.serializeAddress(
            "pause",
            "successor",
            _successorOf(
                _network
            )
        );

        vm.serializeUint(
            "pause",
            "count",
            _vaults.length
        );

        vm.writeJson(
            vm.serializeAddress(
                "pause",
                "vaults",
                _vaults
            ),
            _pausePath(
                _network
            )
        );
    }

    function _pausedByScript(
        string memory _network
    )
        internal
        virtual
        returns (address[] memory)
    {
        if (vm.exists(_pausePath(_network)) == false) {
            return new address[](0);
        }

        string memory record = vm.readFile(
            _pausePath(
                _network
            )
        );

        if (vm.parseJsonAddress(record, ".successor") != _successorOf(_network)) {
            return new address[](0);
        }

        if (vm.parseJsonUint(record, ".count") == 0) {
            return new address[](0);
        }

        return vm.parseJsonAddressArray(
            record,
            ".vaults"
        );
    }

    function _swapBlockPath(
        string memory _network
    )
        internal
        pure
        returns (string memory)
    {
        return string.concat(
            "config/registry-swap.",
            _network,
            ".json"
        );
    }

    function _recordSwapBlock(
        string memory _network,
        uint256 _block
    )
        internal
        virtual
    {
        vm.serializeAddress(
            "swap",
            "successor",
            _successorOf(
                _network
            )
        );

        vm.writeJson(
            vm.serializeUint(
                "swap",
                "swapBlock",
                _block
            ),
            _swapBlockPath(
                _network
            )
        );
    }

    function _swapBlockOf(
        string memory _network
    )
        internal
        virtual
        returns (uint256)
    {
        if (vm.exists(_swapBlockPath(_network)) == false) {
            return 0;
        }

        string memory record = vm.readFile(
            _swapBlockPath(
                _network
            )
        );

        if (vm.parseJsonAddress(record, ".successor") != _successorOf(_network)) {
            return 0;
        }

        return vm.parseJsonUint(
            record,
            ".swapBlock"
        );
    }

    function _importToBlock(
        string memory _network
    )
        internal
        virtual
        returns (uint256)
    {
        return vm.parseJsonUint(
            vm.readFile(
                string.concat(
                    "config/registry-import.",
                    _network,
                    ".json"
                )
            ),
            ".toBlock"
        );
    }

    function _importUsers(
        string memory _network
    )
        internal
        virtual
        returns (address[] memory)
    {
        return vm.parseJsonAddressArray(
            vm.readFile(
                string.concat(
                    "config/registry-import.",
                    _network,
                    ".json"
                )
            ),
            ".users"
        );
    }
}
