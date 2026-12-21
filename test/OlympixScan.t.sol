// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test, Vm} from "forge-std/Test.sol";
import {ANewOne, ANewOneToken} from "../src/ANewOne.sol";
import {UniV3Fixture, IUniPool, IERC20Like, ARC_USDC} from "./utils/UniV3Fixture.sol";

string constant IMG = "data:image/png;base64,iVBORw0KGgo=";

/// @notice Tests for the Olympix BugPoCer scan of 8 Dec 2026 (commit 429bc68). Each test name
///         carries the report section it covers: O-511 is section 5.1.1, O-522 is 5.2.2.
contract OlympixScanMigrationTest is UniV3Fixture {
    ANewOne internal arcade;

    address internal creator = makeAddr("creator");
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    address internal mallory = makeAddr("mallory");

    uint256 internal constant V0 = 4_000e18;
    uint256 internal constant GRAD = 5_000e18;

    address internal tLow; // sorts below USDC: token0 in its pool
    address internal tHigh; // sorts above USDC: token1

    function setUp() public {
        _deployUniswap();
        arcade = new ANewOne(V0, GRAD, address(factory), address(nfpm), ARC_USDC);
        vm.deal(creator, 1_000_000e18);
        vm.deal(alice, 1_000_000e18);
        vm.deal(bob, 1_000_000e18);
        vm.deal(mallory, 1_000_000e18);
        for (uint256 i; i < 64 && (tLow == address(0) || tHigh == address(0)); i++) {
            vm.prank(creator);
            address t = arcade.createToken("T", "T", "", IMG);
            if (t < ARC_USDC) {
                if (tLow == address(0)) tLow = t;
            } else if (tHigh == address(0)) {
                tHigh = t;
            }
        }
        require(tLow != address(0) && tHigh != address(0), "need a token on each side of USDC");
        vm.roll(block.number + arcade.ANTI_SNIPE_BLOCKS() + 1);
        arcade.setMigrationsOpen(true);
    }

    function _graduate(address token) internal {
        vm.prank(alice);
        arcade.buy{value: 6_000e18}(token, 0);
    }

    function _raised(address token) internal view returns (uint256 r) {
        (,,,,, r,) = arcade.info(token);
    }

    function _assertBooks() internal view {
        uint256 sum = arcade.platformFees() + arcade.creatorFees(creator);
        uint256 n = arcade.tokensCount();
        for (uint256 i; i < n; i++) {
            sum += _raised(arcade.allTokens(i));
        }
        assertEq(address(arcade).balance, sum, "native balance == reserves + fee pots");
    }

    /// @dev Mallory initialises the pool above the curve's price and parks full-range liquidity
    ///      there, sized by what she bought on the curve, then lets anyone migrate.
    function _hostileAbove(address token, uint256 buyUsdc, uint256 priceX100) internal returns (address pool) {
        vm.prank(mallory);
        arcade.buy{value: buyUsdc}(token, 0);
        _graduate(token);
        uint256 price = arcade.priceWad(token);
        (address t0, address t1) = _sorted(token);
        vm.startPrank(mallory);
        pool = factory.createPool(t0, t1, FEE);
        IUniPool(pool).initialize(_sqrtAt(token, (price * priceX100) / 100));
        vm.stopPrank();
        uint256 tokens = ANewOneToken(token).balanceOf(mallory);
        // USDC to match her tokens at the hostile price (units of 1e-6), with headroom
        uint256 usdcUnits = (tokens * price * priceX100) / 100 / 1e30 + 1e6;
        _addLiquidity(mallory, token, tokens, usdcUnits);
    }

    // ------------------------------------------------------------------ O-514

    /// Section 5.1.4: the leftover buyback must not carry the pool past the tolerance the
    /// correction swap was held to. Before the fix the report's case (2x price, liquidity a few
    /// percent of ours) opened the pool about 12% over the curve.
    function testFuzz_O514_poolOpensWithinTolerance(bool low, uint256 buySeed, uint256 priceSeed) public {
        address token = low ? tLow : tHigh;
        uint256 buyUsdc = bound(buySeed, 10e18, 400e18);
        uint256 priceX100 = bound(priceSeed, 110, 300);
        address pool = _hostileAbove(token, buyUsdc, priceX100);
        uint256 price = arcade.priceWad(token);
        uint256 feesBefore = arcade.platformFees();

        vm.prank(bob);
        try arcade.migrate(token) {
            // within the 0.5% sqrt band, i.e. about 1% on the price, either way
            assertApproxEqRel(_poolPriceWad(pool, token), price, 0.0101e18, "pool opened at the curve's price");
            assertLt(arcade.platformFees() - feesBefore, 1e16 + 1e12, "leftover USDC went into the pool, not to fees");
            _assertBooks();
        } catch (bytes memory reason) {
            // too deep to pull back within budget: refused, as documented (5.1.2 / F-07)
            assertEq(keccak256(reason), keccak256(abi.encodeWithSignature("Error(string)", "pool price out of reach")));
            assertFalse(arcade.migrated(token));
        }
    }

    function test_O514_reportCase_token0() public {
        _reportCase(tLow);
    }

    function test_O514_reportCase_token1() public {
        _reportCase(tHigh);
    }

    function _reportCase(address token) internal {
        address pool = _hostileAbove(token, 10e18, 200);
        uint256 price = arcade.priceWad(token);
        vm.prank(bob);
        arcade.migrate(token);
        assertApproxEqRel(_poolPriceWad(pool, token), price, 0.0101e18, "pool opened at the curve's price");
        _assertBooks();
    }

    // ------------------------------------------------------------------ O-511

    function test_O511_anyoneReopensAfterPublicDelay() public {
        arcade.setMigrationsOpen(false);
        _graduate(tLow);
        vm.warp(block.timestamp + arcade.REOPEN_DELAY());
        vm.prank(bob);
        vm.expectRevert("too early");
        arcade.reopenCurve(tLow);

        vm.warp(block.timestamp + arcade.PUBLIC_REOPEN_DELAY());
        vm.prank(bob);
        arcade.reopenCurve(tLow);
        assertTrue(arcade.curveReopened(tLow));

        // holders can sell again with no admin anywhere in the path
        uint256 bal = ANewOneToken(tLow).balanceOf(alice);
        vm.startPrank(alice);
        ANewOneToken(tLow).approve(address(arcade), bal / 2);
        arcade.sell(tLow, bal / 2, 0);
        vm.stopPrank();
        _assertBooks();
    }

    function test_O511_adminStillReopensAfterAnHour() public {
        _graduate(tHigh);
        vm.warp(block.timestamp + arcade.REOPEN_DELAY() - 1);
        vm.expectRevert("too early");
        arcade.reopenCurve(tHigh);
        vm.warp(block.timestamp + 1);
        arcade.reopenCurve(tHigh);
        assertTrue(arcade.curveReopened(tHigh));
    }

    function test_O511_reopenedCurveStillMigrates() public {
        _graduate(tLow);
        vm.warp(block.timestamp + arcade.PUBLIC_REOPEN_DELAY() + arcade.REOPEN_DELAY());
        vm.prank(bob);
        arcade.reopenCurve(tLow);
        vm.prank(bob);
        arcade.migrate(tLow);
        assertTrue(arcade.migrated(tLow));
        vm.prank(bob);
        vm.expectRevert("already migrated");
        arcade.reopenCurve(tLow);
    }

    // ------------------------------------------------------------------ O-522

    function test_O522_positionNftIsAccepted() public {
        _graduate(tLow);
        vm.prank(bob);
        arcade.migrate(tLow); // mints the position to the platform through the hook
        assertEq(nfpm.ownerOf(arcade.positionOf(tLow)), address(arcade));
    }

    function test_O522_strayNftIsRefused() public {
        vm.prank(bob);
        vm.expectRevert(bytes("nft"));
        arcade.onERC721Received(bob, bob, 1, "");
    }
}

/// @notice The platform without Uniswap: events, the owner NFT hook and the creator fee window.
contract OlympixScanTest is Test {
    ANewOne arcade;
    address creator = address(0xC0FFEE);
    address alice = address(0xA11CE);
    address bob = address(0xB0B);

    uint256 constant V0 = 4_000e18;
    uint256 constant GRAD = 5_000e18;

    event TokenCreated(address indexed token, address indexed creator, string name, string symbol, string metadataURI);
    event Trade(
        address indexed token,
        address indexed trader,
        bool indexed isBuy,
        uint256 usdcAmount,
        uint256 tokenAmount,
        uint256 newPriceWad
    );
    event Graduated(address indexed token, uint256 raised);
    event FeesClaimed(address indexed who, uint256 amount);
    event CreatorFeesExpired(address indexed creator, uint256 amount);
    event OwnerAdded(address indexed owner);
    event OwnerRemoved(address indexed owner);
    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);

    function setUp() public {
        arcade = new ANewOne(V0, GRAD, address(0), address(0), address(0));
        vm.deal(creator, 100_000e18);
        vm.deal(alice, 100_000e18);
        vm.deal(bob, 100_000e18);
    }

    function _launch() internal returns (address token) {
        vm.prank(creator);
        token = arcade.createToken("Noah's Arc", "NOAH", "ipfs://noah", IMG);
        vm.roll(block.number + 21);
    }

    // ------------------------------------------------------------------ O-513

    /// Section 5.1.3: fees earned a day ago are not swept with a pot whose first fee is a week old.
    function test_O513_freshFeesKeepThePotAlive() public {
        address token = _launch();
        vm.prank(alice);
        arcade.buy{value: 1_000e18}(token, 0); // creator pot starts: 5 USDC
        vm.warp(block.timestamp + 6 days);
        vm.prank(alice);
        arcade.buy{value: 1_000e18}(token, 0); // 5 more, a day before the old deadline
        vm.warp(block.timestamp + 2 days); // 8 days after the first fee, 2 after the last

        assertFalse(arcade.creatorFeeExpired(creator));
        vm.expectRevert("not expired");
        arcade.sweepExpired(creator);

        uint256 before = creator.balance;
        vm.prank(creator);
        arcade.claimCreatorFees();
        assertEq(creator.balance - before, 10e18, "the whole pot is paid");
    }

    function test_O513_aPotLeftAWeekAfterItsLastFeeStillExpires() public {
        address token = _launch();
        vm.prank(alice);
        arcade.buy{value: 1_000e18}(token, 0);
        vm.warp(block.timestamp + arcade.CLAIM_WINDOW() + 1);
        assertTrue(arcade.creatorFeeExpired(creator));
        uint256 plat = arcade.platformFees();
        arcade.sweepExpired(creator);
        assertEq(arcade.platformFees(), plat + 5e18);
        assertEq(arcade.creatorFees(creator), 0);
    }

    function test_O513_deadlineMovesWithEachFee() public {
        address token = _launch();
        vm.prank(alice);
        arcade.buy{value: 1_000e18}(token, 0);
        uint256 first = arcade.creatorFeeDeadline(creator);
        vm.warp(block.timestamp + 3 days);
        vm.prank(alice);
        arcade.buy{value: 1_000e18}(token, 0);
        assertEq(arcade.creatorFeeDeadline(creator), first + 3 days);
    }

    // ------------------------------------------------------------------ O-522 (no Uniswap)

    function test_O522_noNftAcceptedWithoutUniswap() public {
        vm.expectRevert(bytes("nft"));
        arcade.onERC721Received(address(this), address(this), 1, "");
    }

    // ------------------------------------------------------------------ events (mutation testing)

    function test_events_launchAndTokenTransfer() public {
        vm.recordLogs();
        vm.prank(creator);
        address token = arcade.createToken("Noah's Arc", "NOAH", "ipfs://noah", IMG);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        // the token's mint, then TokenCreated and TokenImage from the platform
        assertEq(logs[0].emitter, token);
        assertEq(logs[0].topics[0], Transfer.selector);
        assertEq(address(uint160(uint256(logs[0].topics[2]))), address(arcade));
        assertEq(abi.decode(logs[0].data, (uint256)), arcade.TOTAL_SUPPLY());
        assertEq(logs[1].topics[0], TokenCreated.selector);
        assertEq(address(uint160(uint256(logs[1].topics[1]))), token);
        assertEq(address(uint160(uint256(logs[1].topics[2]))), creator);
    }

    function test_events_tradesAndGraduation() public {
        address token = _launch();
        uint256 q = arcade.quoteBuy(token, 100e18);
        vm.expectEmit(true, true, true, false, address(arcade));
        emit Trade(token, alice, true, 100e18, q, 0);
        vm.prank(alice);
        arcade.buy{value: 100e18}(token, 0);

        vm.startPrank(alice);
        ANewOneToken(token).approve(address(arcade), q);
        uint256 out = arcade.quoteSell(token, q);
        vm.expectEmit(true, true, true, false, address(arcade));
        emit Trade(token, alice, false, out, q, 0);
        arcade.sell(token, q, 0);
        vm.stopPrank();

        vm.expectEmit(true, false, false, false, address(arcade));
        emit Graduated(token, 0);
        vm.prank(bob);
        arcade.buy{value: 6_000e18}(token, 0);
    }

    function test_events_tokenTransferAndApproval() public {
        address token = _launch();
        vm.prank(alice);
        arcade.buy{value: 100e18}(token, 0);
        ANewOneToken t = ANewOneToken(token);

        vm.expectEmit(true, true, false, true, token);
        emit Transfer(alice, bob, 1e18);
        vm.prank(alice);
        t.transfer(bob, 1e18);

        vm.expectEmit(true, true, false, true, token);
        emit Approval(alice, bob, 5e18);
        vm.prank(alice);
        t.approve(bob, 5e18);

        vm.prank(bob);
        t.transferFrom(alice, bob, 2e18);
        assertEq(t.allowance(alice, bob), 3e18, "a spend lowers the allowance");

        vm.prank(alice);
        t.approve(bob, type(uint256).max);
        vm.prank(bob);
        t.transferFrom(alice, bob, 1e18);
        assertEq(t.allowance(alice, bob), type(uint256).max, "an infinite allowance stays infinite");
        assertEq(t.decimals(), 18);
    }

    function test_events_feesAndOwners() public {
        address token = _launch();
        vm.prank(alice);
        arcade.buy{value: 1_000e18}(token, 0);

        vm.expectEmit(true, false, false, true, address(arcade));
        emit FeesClaimed(creator, 5e18);
        vm.prank(creator);
        arcade.claimCreatorFees();

        vm.expectEmit(true, false, false, true, address(arcade));
        emit FeesClaimed(bob, 10e18);
        arcade.withdrawPlatformFees(bob);

        vm.prank(alice);
        arcade.buy{value: 1_000e18}(token, 0);
        vm.warp(block.timestamp + 8 days);
        vm.expectEmit(true, false, false, true, address(arcade));
        emit CreatorFeesExpired(creator, 5e18);
        arcade.sweepExpired(creator);

        vm.expectEmit(true, false, false, false, address(arcade));
        emit OwnerAdded(bob);
        arcade.addOwner(bob);
        vm.expectEmit(true, false, false, false, address(arcade));
        emit OwnerRemoved(bob);
        arcade.removeOwner(bob);
    }

    // ------------------------------------------------------------------ mutation gaps

    function _curve(address token) internal view returns (uint256 v, uint256 r, uint256 raised) {
        (,,, v, r, raised,) = arcade.info(token);
    }

    /// A buy pays out exactly tReserve - ceil(k / (vUsdc + usdcIn)), worked out here on its own.
    function test_mut_buyMatchesTheCurveFormula() public {
        address token = _launch();
        vm.prank(alice);
        arcade.buy{value: 777e18}(token, 0);
        (uint256 v, uint256 r,) = _curve(token);
        uint256 usdcIn = 333e18 - (333e18 * 150) / 10_000;
        uint256 k = v * r;
        uint256 expected = r - (k + (v + usdcIn) - 1) / (v + usdcIn);
        assertEq(arcade.quoteBuy(token, 333e18), expected);
        vm.prank(bob);
        arcade.buy{value: 333e18}(token, 0);
        assertEq(ANewOneToken(token).balanceOf(bob), expected);
    }

    /// quoteSell is the exact amount a sell pays, and the curve formula on its own.
    function test_mut_quoteSellMatchesSell() public {
        address token = _launch();
        vm.prank(alice);
        arcade.buy{value: 2_000e18}(token, 0);
        uint256 amount = ANewOneToken(token).balanceOf(alice) / 3;
        (uint256 v, uint256 r, uint256 raised) = _curve(token);
        uint256 k = v * r;
        uint256 gross = v - (k + (r + amount) - 1) / (r + amount);
        if (gross > raised) gross = raised;
        uint256 expected = gross - (gross * 150) / 10_000;

        uint256 q = arcade.quoteSell(token, amount);
        assertEq(q, expected);
        uint256 before = alice.balance;
        vm.startPrank(alice);
        ANewOneToken(token).approve(address(arcade), amount);
        arcade.sell(token, amount, q);
        vm.stopPrank();
        assertEq(alice.balance - before, q);
    }

    function test_mut_progressBps() public {
        address token = _launch();
        assertEq(arcade.progressBps(token), 0);
        vm.prank(alice);
        arcade.buy{value: 1_000e18}(token, 0);
        (,, uint256 raised) = _curve(token);
        assertEq(arcade.progressBps(token), (raised * 10_000) / GRAD);
        assertEq(arcade.progressBps(token), 1970); // 985 USDC of 5,000
        vm.prank(alice);
        arcade.buy{value: 6_000e18}(token, 0);
        assertEq(arcade.progressBps(token), 10_000);
    }

    /// The wei a split across owners leaves over goes to the first owner, so none is stranded.
    function test_mut_platformSplitRemainderGoesToFirstOwner() public {
        address token = _launch();
        arcade.addOwner(alice);
        arcade.addOwner(bob); // three owners
        uint256 value = 1_000e18 + 100; // platform cut 10e18 + 1 wei: not divisible by 3
        vm.prank(alice);
        arcade.buy{value: value}(token, 0);
        uint256 cut = (value * 150) / 10_000;
        cut -= (cut * 50) / 150;
        uint256 each = cut / 3;
        assertEq(arcade.ownerFees(arcade.owners(1)), each);
        assertEq(arcade.ownerFees(arcade.owners(2)), each);
        assertEq(arcade.ownerFees(arcade.owners(0)), cut - 2 * each);
        assertGt(cut - 3 * each, 0, "the case has a remainder");
        assertEq(arcade.platformFees(), cut);
    }

    receive() external payable {}
}
