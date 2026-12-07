// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {ANewOne, ANewOneToken} from "../src/ANewOne.sol";

/// @notice Tests for the pre-audit review findings (OLYMPIX_SUBMISSION.md). Each test name
///         carries the finding ID it covers.
contract OlympixReviewTest is Test {
    ANewOne arcade;
    address creator = address(0xC0FFEE);
    address alice = address(0xA11CE);
    address bob = address(0xB0B);
    address carol = address(0xCA201);

    uint256 constant V0 = 4_000e18;
    uint256 constant GRAD = 5_000e18;
    string constant IMG = "data:image/png;base64,iVBORw0KGgo=";

    function setUp() public {
        arcade = new ANewOne(V0, GRAD, address(0), address(0), address(0));
        vm.deal(creator, 100_000e18);
        vm.deal(alice, 100_000e18);
        vm.deal(bob, 100_000e18);
    }

    function _launch() internal returns (address token) {
        vm.prank(creator);
        token = arcade.createToken("Noah's Arc", "NOAH", "ipfs://noah", IMG);
        vm.roll(block.number + 21); // past the anti-snipe window
    }

    function _solvent(address token) internal view {
        (,,,,, uint256 raised,) = arcade.info(token);
        assertGe(address(arcade).balance, raised + arcade.platformFees() + arcade.creatorFees(creator), "insolvent");
    }

    // ------------------------------------------------------------------ F-01

    /// An owner who never withdraws (a lost key) used to make removal impossible for good.
    function test_F01_removeOwnerWithUnwithdrawnBalance() public {
        address token = _launch();
        arcade.addOwner(bob);
        vm.prank(alice);
        arcade.buy{value: 1_000e18}(token, 0); // platform cut 10 USDC: 5 each
        assertEq(arcade.ownerFees(bob), 5e18);

        arcade.removeOwner(bob);
        assertFalse(arcade.isOwner(bob));
        assertEq(arcade.formerOwnerFees(), 5e18);
        assertEq(arcade.platformFees(), 10e18, "the departing balance is still counted");

        // from here on bob earns nothing
        vm.prank(alice);
        arcade.buy{value: 1_000e18}(token, 0);
        assertEq(arcade.ownerFees(bob), 5e18);
        assertEq(arcade.ownerFees(address(this)), 15e18);
        _solvent(token);
    }

    /// Any trade credits every owner, so a dust buy between the owner's withdrawal and the
    /// admin's removal used to make the removal revert. It must not any more.
    function test_F01_dustTradeCannotBlockRemoval() public {
        address token = _launch();
        arcade.addOwner(bob);
        vm.prank(alice);
        arcade.buy{value: 1_000e18}(token, 0);
        vm.prank(bob);
        arcade.withdrawPlatformFees(bob);
        assertEq(arcade.ownerFees(bob), 0);

        vm.prank(alice);
        arcade.buy{value: 200}(token, 0); // fee 3 wei: 1 creator, 1 to each owner
        assertGt(arcade.ownerFees(bob), 0);

        arcade.removeOwner(bob); // used to revert with "claim fees first"
        assertFalse(arcade.isOwner(bob));
    }

    function test_F01_formerOwnerWithdrawsOnlyOwnBalance() public {
        address token = _launch();
        arcade.addOwner(bob);
        vm.prank(alice);
        arcade.buy{value: 1_000e18}(token, 0);
        arcade.removeOwner(bob);

        uint256 before = carol.balance;
        vm.prank(bob);
        arcade.withdrawPlatformFees(carol);
        assertEq(carol.balance - before, 5e18);
        assertEq(arcade.formerOwnerFees(), 0);
        assertEq(arcade.ownerFees(address(this)), 5e18, "the other owner's balance is untouched");

        vm.prank(bob);
        vm.expectRevert("nothing");
        arcade.withdrawPlatformFees(bob);
        _solvent(token);
    }

    function test_F01_readdedOwnerBalanceMovesBack() public {
        address token = _launch();
        arcade.addOwner(bob);
        vm.prank(alice);
        arcade.buy{value: 1_000e18}(token, 0);
        arcade.removeOwner(bob);
        assertEq(arcade.formerOwnerFees(), 5e18);

        arcade.addOwner(bob);
        assertEq(arcade.formerOwnerFees(), 0);
        assertEq(arcade.platformFees(), 10e18, "no double count after re-adding");

        vm.prank(bob);
        arcade.withdrawPlatformFees(bob);
        assertEq(arcade.platformFees(), 5e18);
        _solvent(token);
    }

    function testFuzz_F01_ownerChurnKeepsBooks(uint96 a, uint96 b, bool withdrawFirst) public {
        a = uint96(bound(a, 1e15, 20_000e18));
        b = uint96(bound(b, 1e15, 20_000e18));
        address token = _launch();
        arcade.addOwner(bob);
        vm.prank(alice);
        arcade.buy{value: a}(token, 0);
        if (withdrawFirst) {
            vm.prank(bob);
            arcade.withdrawPlatformFees(bob);
        }
        arcade.removeOwner(bob);
        vm.prank(alice);
        arcade.buy{value: b}(token, 0);
        _solvent(token);

        uint256 left = arcade.ownerFees(bob);
        assertEq(arcade.formerOwnerFees(), left);
        if (left > 0) {
            vm.prank(bob);
            arcade.withdrawPlatformFees(bob);
        }
        assertEq(arcade.formerOwnerFees(), 0);
        assertEq(arcade.platformFees(), arcade.ownerFees(address(this)));
        _solvent(token);
    }

    // ------------------------------------------------------------------ F-04

    function test_F04_ownerSetIsCapped() public {
        uint256 cap = arcade.MAX_OWNERS();
        for (uint256 i = arcade.ownersCount(); i < cap; i++) {
            arcade.addOwner(address(uint160(0x1000 + i)));
        }
        assertEq(arcade.ownersCount(), cap);
        vm.expectRevert("too many owners");
        arcade.addOwner(address(0x9999));

        // A full owner set costs each trade about one fee-slot write per extra owner, nothing more.
        // Measured against the same trade on a one-owner platform rather than against a fixed
        // number, so the bound does not move with the compiler or forge version.
        ANewOne solo = new ANewOne(V0, GRAD, address(0), address(0), address(0));
        vm.prank(creator);
        address soloToken = solo.createToken("Noah's Arc", "NOAH", "ipfs://noah", IMG);
        address token = _launch();

        uint256 g = gasleft();
        vm.prank(alice);
        solo.buy{value: 100e18}(soloToken, 0);
        uint256 oneOwner = g - gasleft();

        g = gasleft();
        vm.prank(alice);
        arcade.buy{value: 100e18}(token, 0);
        uint256 fullSet = g - gasleft();

        emit log_named_uint("trade gas, one owner", oneOwner);
        emit log_named_uint("trade gas, full owner set", fullSet);
        assertLt(fullSet - oneOwner, (cap - 1) * 30_000, "each extra owner costs more than one fee-slot write");
    }

    // ------------------------------------------------------------------ F-05

    function test_F05_withdrawToZeroAddressReverts() public {
        address token = _launch();
        vm.prank(alice);
        arcade.buy{value: 1_000e18}(token, 0);
        uint256 owed = arcade.ownerFees(address(this));
        vm.expectRevert("zero to");
        arcade.withdrawPlatformFees(address(0));
        assertEq(arcade.ownerFees(address(this)), owed, "nothing burned");
    }

    // ------------------------------------------------------------------ F-11

    function test_F11_viewsRejectUnknownToken() public {
        address nope = address(0xdead01);
        vm.expectRevert("unknown token");
        arcade.quoteBuy(nope, 1e18);
        vm.expectRevert("unknown token");
        arcade.quoteBuy(nope, 0); // used to fail with an arithmetic underflow instead
        vm.expectRevert("unknown token");
        arcade.quoteSell(nope, 1e18);
        vm.expectRevert("unknown token");
        arcade.priceWad(nope); // used to fail with a division by zero instead
    }

    function test_F11_viewsUnchangedForKnownToken() public {
        address token = _launch();
        uint256 q = arcade.quoteBuy(token, 100e18);
        vm.prank(alice);
        arcade.buy{value: 100e18}(token, q);
        assertEq(ANewOneToken(token).balanceOf(alice), q);
        assertGt(arcade.priceWad(token), 0);
    }

    // ------------------------------------------------------------------ F-22

    function test_F22_immutableTotalSupplyReadsAsBefore() public {
        address token = _launch();
        assertEq(ANewOneToken(token).totalSupply(), arcade.TOTAL_SUPPLY());
        assertEq(ANewOneToken(token).balanceOf(address(arcade)), arcade.TOTAL_SUPPLY());
    }

    receive() external payable {}
}
