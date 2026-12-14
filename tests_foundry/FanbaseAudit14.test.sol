// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.4;

import {IERC1155} from "@0xsequence/erc-1155/contracts/interfaces/IERC1155.sol";
import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IFnbswapExchange20} from "src/contracts/interfaces/IFnbswapExchange20.sol";
import {FnbswapExchange20} from "src/contracts/exchange/FnbswapExchange20.sol";
import {FnbswapFactory20} from "src/contracts/exchange/FnbswapFactory20.sol";
import {ERC1155Mock} from "src/contracts/mocks/ERC1155Mock.sol";
import {ERC1155RoyaltyMock} from "src/contracts/mocks/ERC1155RoyaltyMock.sol";
import {Fnbswap20TestHelper} from "./utils/Fnbswap20TestHelper.test.sol";

interface IEx is IFnbswapExchange20, IERC1155 {}

interface ICurrencyHook {
    function onCurrency() external;
}

/// a currency that tells the receiver about every transfer, like ERC-777
contract HookCurrency is ERC20("H", "H") {
    mapping(address => bool) internal hooked;

    function hookMe() external {
        hooked[msg.sender] = true;
    }

    function mint(address to, uint256 v) external {
        _mint(to, v);
    }

    function _afterTokenTransfer(address, address to, uint256) internal override {
        if (hooked[to]) ICurrencyHook(to).onCurrency();
    }
}

/// a trader that calls the exchange again from inside a transfer
contract Reenterer is ICurrencyHook {
    address internal target;
    bytes internal again;
    bool internal armed;
    bool public tried;
    bool public entered;
    string public reason;

    function arm(address t, bytes calldata data) external {
        (target, again, armed, tried, entered) = (t, data, true, false, false);
    }

    function call(address t, bytes calldata data) external {
        (bool ok,) = t.call(data);
        require(ok, "outer call failed");
    }

    function onCurrency() external override {
        if (!armed) return;
        armed = false;
        tried = true;
        bytes memory ret;
        (entered, ret) = target.call(again);
        if (!entered && ret.length > 68) {
            assembly {
                ret := add(ret, 4)
            }
            reason = abi.decode(ret, (string));
        }
    }

    function onERC1155Received(address, address, uint256, uint256, bytes calldata) external pure returns (bytes4) {
        return 0xf23a6e61;
    }

    function onERC1155BatchReceived(address, address, uint256[] calldata, uint256[] calldata, bytes calldata)
        external
        pure
        returns (bytes4)
    {
        return 0xbc197c81;
    }
}

/**
 * Audit 2026-12-14: the price of one LP token cannot be pushed up, and tests for checks that no other
 * test noticed missing (reentrancy, who may call the receiver hooks, royalty limits, deadline, refund).
 */
contract FanbaseAudit14Test is Fnbswap20TestHelper {
    uint256 constant ID = 1;
    address immutable LP1 = makeAddr("LP1");
    address immutable LP2 = makeAddr("LP2");
    address immutable TREASURY = makeAddr("TREASURY");
    address immutable ARTIST = makeAddr("ARTIST");

    FnbswapFactory20 factory;
    HookCurrency cur;
    ERC1155Mock nft;
    IEx ex;

    function setUp() external {
        factory = new FnbswapFactory20(address(this), TREASURY, 100);
        cur = new HookCurrency();
        nft = new ERC1155Mock();
        ex = _exchange(address(nft));
        _prepare(LP1);
        _prepare(LP2);
    }

    function _exchange(address collection) internal returns (IEx) {
        factory.createExchange(collection, address(cur), 10);
        return IEx(factory.tokensToExchange(collection, address(cur), 10));
    }

    function _prepare(address who) internal {
        nft.mintMock(who, ID, 1000, "");
        cur.mint(who, 1000e18);
        vm.startPrank(who);
        nft.setApprovalForAll(address(ex), true);
        cur.approve(address(ex), type(uint256).max);
        vm.stopPrank();
    }

    function _one(uint256 v) internal pure returns (uint256[] memory a) {
        a = new uint256[](1);
        a[0] = v;
    }

    function _add(address who, uint256 tokens, uint256 maxCurrency) internal {
        vm.prank(who);
        nft.safeTransferFrom(who, address(ex), ID, tokens, encodeAddLiquidity(_one(maxCurrency), block.timestamp));
    }

    function _remove(address who, uint256 lp) internal {
        vm.prank(who);
        ex.safeTransferFrom(who, address(ex), ID, lp, _removeData());
    }

    function _removeData() internal view returns (bytes memory) {
        return encodeRemoveLiquidity(_one(0), _one(0), block.timestamp + 1);
    }

    function _supply() internal view returns (uint256) {
        return ex.getTotalSupply(_one(ID))[0];
    }

    // ---------- LP tokens left after a removal ----------

    /// the attack needs a pool with a handful of LP tokens
    function test_removalCannotLeaveFewLpTokens() external {
        _add(LP1, 4, 1000);
        vm.expectRevert("NE20#34");
        _remove(LP1, 999);
        vm.expectRevert("NE20#34");
        _remove(LP1, 1);
        _remove(LP1, 1000); // everything is always possible
        assertEq(_supply(), 0);
        assertEq(nft.balanceOf(LP1, ID), 1000);
        assertEq(cur.balanceOf(LP1), 1000e18);
    }

    function test_removalMayLeaveThousandLpTokens() external {
        _add(LP1, 100, 10e18);
        _remove(LP1, 10e18 - 1000);
        assertEq(_supply(), 1000);
        _remove(LP1, 1000);
        assertEq(_supply(), 0);
    }

    /// the price of the minimum: while somebody else holds a few LP tokens, 1000 LP tokens and with them
    /// one whole token stay in the pool, until one of the two has all of them
    function test_smallProviderKeepsOneTokenInThePool() external {
        _add(LP1, 100, 100e18);
        vm.prank(LP1);
        ex.safeTransferFrom(LP1, LP2, ID, 1, "");
        uint256 mine = ex.balanceOf(LP1, ID);
        vm.expectRevert("NE20#34");
        _remove(LP1, mine);
        _remove(LP1, mine - 999);
        assertEq(_supply(), 1000);
        assertEq(nft.balanceOf(LP1, ID), 999);
        assertEq(nft.balanceOf(address(ex), ID), 1);
        vm.expectRevert("NE20#34");
        _remove(LP1, 999);
        vm.expectRevert("NE20#34");
        _remove(LP2, 1);

        vm.prank(LP2);
        ex.safeTransferFrom(LP2, LP1, ID, 1, "");
        _remove(LP1, 1000);
        assertEq(_supply(), 0);
        assertEq(nft.balanceOf(LP1, ID), 1000);
    }

    /// many LP tokens left, but no currency: refused too, otherwise prices would divide by zero
    function test_removalCannotEmptyCurrencyReserve() external {
        _add(LP1, 1, 1e10);
        nft.mintMock(LP2, ID, 3e9, "");
        vm.prank(LP2);
        nft.safeTransferFrom(LP2, address(ex), ID, 3e9, encodeSellTokens(LP2, 0, block.timestamp));
        assertEq(ex.getCurrencyReserves(_one(ID))[0], 4);
        vm.expectRevert("NE20#34");
        _remove(LP1, 1e10 - 2000); // twice the minimum of LP tokens would stay
        _remove(LP1, 1e10);
        assertEq(_supply(), 0);
    }

    // ---------- reentrancy ----------

    /// from inside a purchase, none of the four operations can be entered
    function test_nothingCanBeReenteredFromBuy() external {
        Reenterer r = _reenterer();
        bytes[4] memory inner = [
            abi.encodeCall(ex.buyTokens, (_one(ID), _one(1), 100e18, block.timestamp, address(r))),
            _send(address(r), encodeSellTokens(address(r), 0, block.timestamp), 1),
            _send(address(r), encodeAddLiquidity(_one(10e18), block.timestamp), 1),
            _send(address(r), _removeData(), 1e18)
        ];
        address[4] memory target = [address(ex), address(nft), address(nft), address(ex)];
        for (uint256 i; i < 4; ++i) {
            r.arm(target[i], inner[i]);
            r.call(address(ex), abi.encodeCall(ex.buyTokens, (_one(ID), _one(2), 100e18, block.timestamp, address(r))));
            assertTrue(r.tried());
            assertFalse(r.entered());
            assertEq(r.reason(), "ReentrancyGuard: reentrant call");
        }
        // each of them works on its own, so it was the guard that stopped them
        for (uint256 i; i < 4; ++i) r.call(target[i], inner[i]);
    }

    function test_nothingCanBeReenteredFromSellAndRemove() external {
        Reenterer r = _reenterer();
        bytes memory buy = abi.encodeCall(ex.buyTokens, (_one(ID), _one(1), 100e18, block.timestamp, address(r)));
        r.arm(address(ex), buy);
        r.call(address(nft), _send(address(r), encodeSellTokens(address(r), 0, block.timestamp), 1));
        assertTrue(r.tried() && !r.entered());
        r.arm(address(ex), buy);
        r.call(address(ex), _send(address(r), _removeData(), 1e18));
        assertTrue(r.tried() && !r.entered());
    }

    function _reenterer() internal returns (Reenterer r) {
        r = new Reenterer();
        nft.mintMock(address(r), ID, 1000, "");
        cur.mint(address(r), 1000e18);
        r.call(address(cur), abi.encodeCall(cur.approve, (address(ex), type(uint256).max)));
        r.call(address(nft), _send(address(r), encodeAddLiquidity(_one(100e18), block.timestamp), 100));
        r.call(address(cur), abi.encodeCall(cur.hookMe, ()));
    }

    function _send(address from, bytes memory data, uint256 amount) internal view returns (bytes memory) {
        return abi.encodeCall(nft.safeTransferFrom, (from, address(ex), ID, amount, data));
    }

    // ---------- who may call the receiver hooks ----------

    /// anyone can call the hooks: without a real transfer nothing may be sold, added or removed
    function test_fakeReceiverCallsRefused() external {
        _add(LP1, 100, 100e18);
        address thief = makeAddr("thief");
        vm.startPrank(thief);
        vm.expectRevert("NE20#22");
        ex.onERC1155Received(thief, thief, ID, 10, encodeSellTokens(thief, 0, block.timestamp));
        vm.expectRevert("NE20#24");
        ex.onERC1155Received(LP2, LP2, ID, 10, encodeAddLiquidity(_one(100e18), block.timestamp));
        vm.expectRevert("NE20#25");
        ex.onERC1155Received(thief, thief, ID, 50e18, _removeData());
        vm.stopPrank();
    }

    /// LP tokens cannot be sold as NFTs, NFTs cannot be redeemed as LP tokens
    function test_tokensCannotStandInForEachOther() external {
        _add(LP1, 100, 100e18);
        vm.startPrank(LP1);
        vm.expectRevert("NE20#22");
        ex.safeTransferFrom(LP1, address(ex), ID, 10, encodeSellTokens(LP1, 0, block.timestamp));
        vm.expectRevert("NE20#24");
        ex.safeTransferFrom(LP1, address(ex), ID, 10, encodeAddLiquidity(_one(100e18), block.timestamp));
        vm.expectRevert("NE20#25");
        nft.safeTransferFrom(LP1, address(ex), ID, 10, _removeData());
        vm.stopPrank();
    }

    // ---------- royalty limits ----------

    function test_collectionRoyaltyCappedAtQuarter() external {
        ERC1155RoyaltyMock c = new ERC1155RoyaltyMock();
        c.setFee(9500);
        c.setFeeRecipient(ARTIST);
        FnbswapExchange20 e = FnbswapExchange20(address(_exchange(address(c))));
        (address to, uint256 royalty) = e.getRoyaltyInfo(ID, 100e18);
        assertEq(to, ARTIST);
        assertEq(royalty, 25e18);
        c.setFee(1000);
        (, royalty) = e.getRoyaltyInfo(ID, 100e18);
        assertEq(royalty, 10e18);

        // a collection with its own royalty gets no global one
        vm.expectRevert("NE20#30");
        e.setRoyaltyInfo(100, ARTIST);
    }

    function test_globalRoyaltyLimits() external {
        FnbswapExchange20 e = FnbswapExchange20(address(ex));
        vm.expectRevert("NE20#31");
        e.setRoyaltyInfo(2501, ARTIST);
        e.setRoyaltyInfo(2500, ARTIST);
        assertEq(e.getGlobalRoyaltyFee(), 2500);
        vm.prank(LP1);
        vm.expectRevert();
        e.setRoyaltyInfo(0, LP1);
        assertEq(e.getGlobalRoyaltyFee(), 2500);
    }

    // ---------- deadline and refund ----------

    function test_removalAfterDeadlineRefused() external {
        _add(LP1, 100, 100e18);
        bytes memory data = encodeRemoveLiquidity(_one(0), _one(0), block.timestamp);
        vm.prank(LP1);
        vm.expectRevert("NE20#15");
        ex.safeTransferFrom(LP1, address(ex), ID, 1e18, data);
    }

    /// as in Niftyswap: NFTs and the unspent currency both go to the recipient named by the buyer
    function test_refundGoesToRecipient() external {
        _add(LP1, 100, 100e18);
        address friend = makeAddr("friend");
        uint256 price = ex.getPrice_currencyToToken(_one(ID), _one(5))[0];
        uint256 before = cur.balanceOf(LP2);
        vm.prank(LP2);
        ex.buyTokens(_one(ID), _one(5), price + 7e18, block.timestamp, friend);
        assertEq(before - cur.balanceOf(LP2), price + 7e18);
        assertEq(cur.balanceOf(friend), 7e18);
        assertEq(nft.balanceOf(friend, ID), 5);
    }
}
