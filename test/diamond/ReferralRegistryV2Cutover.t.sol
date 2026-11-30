// SPDX-License-Identifier: UNLICENSED

pragma solidity =0.8.36;

import {Client} from "@chainlink/contracts-ccip/contracts/libraries/Client.sol";

import {WiseTelecomNodesDiamond} from "../../src/diamond/vault/WiseTelecomNodesDiamond.sol";
import {WiseTelecomNodesDiamondErrors} from "../../src/diamond/vault/WiseTelecomNodesDiamondErrors.sol";
import {AdminFacet} from "../../src/diamond/vault/facets/AdminFacet.sol";
import {BridgeFacet} from "../../src/diamond/vault/facets/BridgeFacet.sol";
import {ReferralFacet} from "../../src/diamond/vault/facets/ReferralFacet.sol";
import {ReferralRegistry} from "../../src/registry/ReferralRegistry.sol";
import {IReferralRegistryV2Surface} from "../registry/pending/utils/IReferralRegistryV2Surface.sol";
import {ReferralRegistryV2Fixture} from "../registry/pending/utils/ReferralRegistryV2Fixture.sol";
import {ReferralRegistryV2Declarations} from "../../src/registry/pending/ReferralRegistryV2Declarations.sol";

import {WiseTelecomNodesCohortBridgeCarryTest} from "./WiseTelecomNodesCohortBridgeCarry.t.sol";

/**
 * @dev The move of an armed vault from its registry to the successor
 * registry, on real diamonds: propose the pointer, wait the three days,
 * disarm, execute, import, finalize, re-arm. The scenarios pin that the
 * pointer cannot move while armed, that a referral deposit reverts and a
 * plain deposit works while the import is open, that stake credited
 * before the move keeps its referrer and its book afterwards, that a
 * flip marked on the predecessor and never poked migrates through the
 * successor, and that a bridge delivery under a referrer chain of 2,600
 * lands its carried book inside the armed budget of 5,000,000 gas,
 * whether or not the destination knew the pair.
 */
contract ReferralRegistryV2CutoverTest is WiseTelecomNodesCohortBridgeCarryTest {

    uint256 internal constant POINTER_DELAY = 3 days;

    uint256 internal constant ARMED_BRIDGE_GAS = 5_000_000;

    function _deploySuccessor(
        WiseTelecomNodesDiamond _vault,
        ReferralRegistry _previous,
        uint256 _rank
    )
        internal
        returns (IReferralRegistryV2Surface successor)
    {
        successor = ReferralRegistryV2Fixture._deploy(
            address(this),
            _rank,
            address(_previous)
        );

        successor.setAllowedVault(
            address(_vault),
            true
        );

        successor.setCcipRouter(
            address(router)
        );

        AdminFacet(address(_vault)).proposeReferralRegistry(
            address(successor)
        );
    }

    function _swapPointer(
        WiseTelecomNodesDiamond _vault
    )
        internal
    {
        AdminFacet(address(_vault)).setCohortSyncEnabled(
            false
        );

        AdminFacet(address(_vault)).executeReferralRegistryChange();
    }

    function _closeAndRearm(
        WiseTelecomNodesDiamond _vault,
        IReferralRegistryV2Surface _successor,
        address[] memory _users
    )
        internal
    {
        _successor.importRecords(
            _users
        );

        _successor.finalizeSyncSetup();

        AdminFacet(address(_vault)).setCohortSyncEnabled(
            true
        );
    }

    function _pair(
        address _first,
        address _second
    )
        internal
        pure
        returns (address[] memory users)
    {
        users = new address[](2);

        users[0] = _first;

        users[1] = _second;
    }

    function _buildUpline(
        IReferralRegistryV2Surface _registry,
        address _vault,
        address _bottom,
        uint256 _depth
    )
        internal
    {
        address lower = _bottom;

        for (uint256 i; i < _depth; ++i) {

            address upper = address(
                uint160(0x500000 + i)
            );

            vm.prank(
                _vault
            );

            _registry.assignReferrer(
                lower,
                upper
            );

            lower = upper;
        }
    }

    function _deliverCapped(
        IReferralRegistryV2Surface _destination,
        uint256 _messageId
    )
        internal
        returns (uint256 gasUsed)
    {
        Client.Any2EVMMessage memory message = Client.Any2EVMMessage({
            messageId: bytes32(_messageId),
            sourceChainSelector: SELECTOR_A,
            sender: abi.encode(address(vaultA)),
            data: router.lastData(),
            destTokenAmounts: new Client.EVMTokenAmount[](0)
        });

        vm.cool(
            address(_destination)
        );

        vm.prank(
            address(router)
        );

        uint256 gasBefore = gasleft();

        BridgeFacet(address(vaultB)).ccipReceive{gas: ARMED_BRIDGE_GAS}(
            message
        );

        gasUsed = gasBefore
            - gasleft();
    }

    function test_cutover_creditedStakeKeepsReferrerAndBook()
        public
    {
        _armBoth();

        _depositWithReferralOn(
            vaultA,
            user1,
            DEPOSIT,
            refA
        );

        IReferralRegistryV2Surface successor = _deploySuccessor(
            vaultA,
            registryA,
            0
        );

        vm.warp(
            block.timestamp + POINTER_DELAY
        );

        vm.expectRevert(
            WiseTelecomNodesDiamondErrors.ReferralRegistryChangeWhileArmed.selector
        );

        AdminFacet(address(vaultA)).executeReferralRegistryChange();

        _swapPointer(
            vaultA
        );

        assertEq(
            AdminFacet(address(vaultA)).getReferralRegistry(),
            address(successor)
        );

        _fundAndApproveOn(
            vaultA,
            user2,
            DEPOSIT_B
        );

        vm.prank(
            user2
        );

        vm.expectRevert(
            ReferralRegistryV2Declarations.ImportOpen.selector
        );

        ReferralFacet(address(vaultA)).depositWithReferral(
            DEPOSIT_B,
            refB
        );

        _depositOn(
            vaultA,
            user2,
            DEPOSIT_B
        );

        _closeAndRearm(
            vaultA,
            successor,
            _pair(
                user1,
                refA
            )
        );

        assertEq(
            ReferralFacet(address(vaultA)).getReferrerOf(
                user1
            ),
            refA
        );

        assertEq(
            _recorderOf(
                vaultA
            ).getCohortScore(
                refA
            ),
            DEPOSIT
        );

        _depositWithReferralOn(
            vaultA,
            user1,
            DEPOSIT_B,
            refB
        );

        assertEq(
            successor.referrerOf(
                user1
            ),
            refA
        );

        assertEq(
            _recorderOf(
                vaultA
            ).getCohortScore(
                refA
            ),
            DEPOSIT + DEPOSIT_B
        );

        assertEq(
            _recorderOf(
                vaultA
            ).getCohortScore(
                refB
            ),
            0
        );

        vm.prank(
            user1
        );

        vaultA.transfer(
            buyer,
            DEPOSIT + DEPOSIT_B
        );

        _recorderOf(
            vaultA
        ).syncReferee(
            user1
        );

        assertEq(
            _recorderOf(
                vaultA
            ).getCohortScore(
                refA
            ),
            0
        );

        assertEq(
            _recorderOf(
                vaultA
            ).getAttributedContribution(
                user1
            ),
            0
        );
    }

    function test_cutover_unpokedFlipMigratesThroughSuccessor()
        public
    {
        _armBoth();

        _depositWithReferralOn(
            vaultA,
            user1,
            DEPOSIT,
            refA
        );

        registryA.proposeCorrectReferrer(
            user1,
            refB
        );

        IReferralRegistryV2Surface successor = _deploySuccessor(
            vaultA,
            registryA,
            0
        );

        vm.warp(
            block.timestamp + POINTER_DELAY
        );

        registryA.executeCorrectReferrer(
            user1
        );

        assertEq(
            registryA.pendingFlip(
                address(vaultA),
                user1
            ),
            refA
        );

        _swapPointer(
            vaultA
        );

        _closeAndRearm(
            vaultA,
            successor,
            _pair(
                user1,
                refA
            )
        );

        assertEq(
            successor.referrerOf(
                user1
            ),
            refB
        );

        assertEq(
            successor.effectiveReferrerOf(
                user1,
                address(vaultA)
            ),
            refA
        );

        assertEq(
            _recorderOf(
                vaultA
            ).getCohortScore(
                refA
            ),
            DEPOSIT
        );

        successor.pokeMigration(
            user1
        );

        assertEq(
            successor.pendingFlip(
                address(vaultA),
                user1
            ),
            address(0)
        );

        assertEq(
            _recorderOf(
                vaultA
            ).getCohortScore(
                refA
            ),
            0
        );

        assertEq(
            _recorderOf(
                vaultA
            ).getCohortScore(
                refB
            ),
            DEPOSIT
        );
    }

    function test_cutover_deepUpline_bridgeLandsInsideArmedBudget()
        public
    {
        _armBoth();

        _depositWithReferralOn(
            vaultA,
            user1,
            DEPOSIT,
            refA
        );

        IReferralRegistryV2Surface successorA = _deploySuccessor(
            vaultA,
            registryA,
            0
        );

        IReferralRegistryV2Surface successorB = _deploySuccessor(
            vaultB,
            registryB,
            1
        );

        vm.warp(
            block.timestamp + POINTER_DELAY
        );

        _swapPointer(
            vaultA
        );

        _swapPointer(
            vaultB
        );

        _closeAndRearm(
            vaultA,
            successorA,
            _pair(
                user1,
                refA
            )
        );

        _closeAndRearm(
            vaultB,
            successorB,
            _pair(
                user1,
                refA
            )
        );

        _buildUpline(
            successorB,
            address(vaultB),
            refA,
            2_600
        );

        router.setRelayEnabled(
            false
        );

        _bridgeAs(
            user1,
            vaultA,
            SELECTOR_B,
            BRIDGE_AMOUNT
        );

        assertEq(
            successorB.referrerOf(
                user1
            ),
            address(0)
        );

        uint256 gasUnknownPair = _deliverCapped(
            successorB,
            0xC201
        );

        emit log_named_uint(
            "GAS|bridge delivery, upline 2,600, pair unknown on the destination",
            gasUnknownPair
        );

        assertEq(
            successorB.referrerOf(
                user1
            ),
            refA
        );

        assertEq(
            _recorderOf(
                vaultB
            ).getAttributedContribution(
                user1
            ),
            BRIDGE_AMOUNT
        );

        assertEq(
            _recorderOf(
                vaultB
            ).getCohortScore(
                refA
            ),
            BRIDGE_AMOUNT
        );

        _bridgeAs(
            user1,
            vaultA,
            SELECTOR_B,
            BRIDGE_AMOUNT
        );

        uint256 gasKnownPair = _deliverCapped(
            successorB,
            0xC202
        );

        emit log_named_uint(
            "GAS|bridge delivery, upline 2,600, pair known on the destination",
            gasKnownPair
        );

        assertEq(
            vaultB.balanceOf(
                user1
            ),
            2 * BRIDGE_AMOUNT
        );

        assertEq(
            _recorderOf(
                vaultB
            ).getCohortScore(
                refA
            ),
            2 * BRIDGE_AMOUNT
        );

        assertLt(
            gasUnknownPair,
            1_000_000
        );

        assertLt(
            gasKnownPair,
            1_000_000
        );
    }
}
