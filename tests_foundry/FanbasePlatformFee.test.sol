// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.4;

import {IERC1155} from "@0xsequence/erc-1155/contracts/interfaces/IERC1155.sol";
import {IFnbswapExchange20} from "src/contracts/interfaces/IFnbswapExchange20.sol";
import {FnbswapFactory20} from "src/contracts/exchange/FnbswapFactory20.sol";
import {FnbswapExchange20} from "src/contracts/exchange/FnbswapExchange20.sol";
import {ERC1155Mock} from "src/contracts/mocks/ERC1155Mock.sol";
import {ERC20TokenMock} from "src/contracts/mocks/ERC20TokenMock.sol";
import {Fnbswap20TestHelper} from "./utils/Fnbswap20TestHelper.test.sol";

interface IExP is IFnbswapExchange20, IERC1155 {}

/// ERC-20 that returns nothing from transfer functions (like USDT)
contract NoReturnToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 v) external {
        balanceOf[to] += v;
    }

    function approve(address s, uint256 v) external {
        allowance[msg.sender][s] = v;
    }

    function transfer(address to, uint256 v) external {
        balanceOf[msg.sender] -= v;
        balanceOf[to] += v;
    }

    function transferFrom(address f, address to, uint256 v) external {
        allowance[f][msg.sender] -= v;
        balanceOf[f] -= v;
        balanceOf[to] += v;
    }
}

/// ERC-20 that returns false instead of reverting
contract FalseToken {
    function balanceOf(address) external pure returns (uint256) {
        return 0;
    }

    function transfer(address, uint256) external pure returns (bool) {
        return false;
    }

    function transferFrom(address, address, uint256) external pure returns (bool) {
        return false;
    }
}

/// ERC-20 that keeps 1% of every transfer as a fee
contract FeeOnTransferToken {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mockMint(address to, uint256 v) external {
        balanceOf[to] += v;
    }

    function approve(address s, uint256 v) external returns (bool) {
        allowance[msg.sender][s] = v;
        return true;
    }

    function transfer(address to, uint256 v) external returns (bool) {
        balanceOf[msg.sender] -= v;
        balanceOf[to] += v - v / 100;
        return true;
    }

    function transferFrom(address f, address to, uint256 v) external returns (bool) {
        allowance[f][msg.sender] -= v;
        balanceOf[f] -= v;
        balanceOf[to] += v - v / 100;
        return true;
    }
}

/**
 * Fanbase changes to the exchange:
 * - platform fee on every buy and sell, credited to the factory's recipient like a royalty;
 * - SafeERC20 for currency transfers;
 * - no extra fees and no DepositTokens method.
 */
contract FanbasePlatformFeeTest is Fnbswap20TestHelper {
    uint256 constant LP_FEE = 10; // 1%
    uint256 constant FEE = 100; // 1% platform fee
    uint256 constant ROYALTY = 500; // 5%
    uint256 constant ID = 1;
    address immutable LP = makeAddr("LP");
    address immutable TRADER = makeAddr("TRADER");
    address immutable TREASURY = makeAddr("TREASURY");
    address immutable ARTIST = makeAddr("ARTIST");

    FnbswapFactory20 factory;
    IExP ex;
    ERC1155Mock nft;
    ERC20TokenMock cur;

    function setUp() external {
        factory = new FnbswapFactory20(address(this), TREASURY, FEE);
        nft = new ERC1155Mock();
        cur = new ERC20TokenMock();
        factory.createExchange(address(nft), address(cur), LP_FEE);
        ex = IExP(factory.tokensToExchange(address(nft), address(cur), LP_FEE));
        FnbswapExchange20(address(ex)).setRoyaltyInfo(ROYALTY, ARTIST);

        address[2] memory u = [LP, TRADER];
        for (uint256 i; i < 2; ++i) {
            nft.mintMock(u[i], ID, 1000, "");
            cur.mockMint(u[i], 1e30);
            vm.startPrank(u[i]);
            nft.setApprovalForAll(address(ex), true);
            cur.approve(address(ex), type(uint256).max);
            vm.stopPrank();
        }
        vm.prank(LP);
        nft.safeBatchTransferFrom(
            LP, address(ex), _one(ID), _one(100), encodeAddLiquidity(_one(100e18), block.timestamp)
        );
    }

    function _one(uint256 v) internal pure returns (uint256[] memory a) {
        a = new uint256[](1);
        a[0] = v;
    }

    function _reserves() internal view returns (uint256 currencyReserve, uint256 tokenReserve) {
        currencyReserve = ex.getCurrencyReserves(_one(ID))[0];
        tokenReserve = nft.balanceOf(address(ex), ID);
    }

    function _buy(uint256 n) internal returns (uint256 paid) {
        uint256 before = cur.balanceOf(TRADER);
        vm.prank(TRADER);
        ex.buyTokens(_one(ID), _one(n), 1e30, block.timestamp, TRADER);
        paid = before - cur.balanceOf(TRADER);
    }

    function _sell(uint256 n) internal returns (uint256 got) {
        uint256 before = cur.balanceOf(TRADER);
        vm.prank(TRADER);
        nft.safeBatchTransferFrom(TRADER, address(ex), _one(ID), _one(n), encodeSellTokens(TRADER, 0, block.timestamp));
        got = cur.balanceOf(TRADER) - before;
    }

    // ---------- platform fee ----------

    function test_buy_paysPlatformFeeOnTop() external {
        (uint256 cr, uint256 tr) = _reserves();
        uint256 cost = ex.getBuyPrice(5, cr, tr);
        uint256 quote = ex.getPrice_currencyToToken(_one(ID), _one(5))[0];

        uint256 paid = _buy(5);

        uint256 royalty = cost * ROYALTY / 10000;
        uint256 fee = cost * FEE / 10000;
        assertGt(fee, 0);
        assertEq(paid, cost + royalty + fee);
        assertEq(quote, paid);
        assertEq(ex.getRoyaltiesNumerator(TREASURY), fee * 10000);
        assertEq(ex.getRoyaltiesNumerator(ARTIST), royalty * 10000);
        // the pool gets only the trade cost
        assertEq(ex.getCurrencyReserves(_one(ID))[0], cr + cost);
    }

    function test_sell_takesPlatformFeeOut() external {
        (uint256 cr, uint256 tr) = _reserves();
        uint256 amount = ex.getSellPrice(5, tr, cr);
        uint256 quote = ex.getPrice_tokenToCurrency(_one(ID), _one(5))[0];

        uint256 got = _sell(5);

        uint256 royalty = amount * ROYALTY / 10000;
        uint256 fee = amount * FEE / 10000;
        assertGt(fee, 0);
        assertEq(got, amount - royalty - fee);
        assertEq(quote, got);
        assertEq(ex.getRoyaltiesNumerator(TREASURY), fee * 10000);
        assertEq(ex.getCurrencyReserves(_one(ID))[0], cr - amount);
    }

    function test_treasuryClaimsFee() external {
        _buy(5);
        _sell(3);
        uint256 owed = ex.getRoyaltiesNumerator(TREASURY) / 10000;
        assertGt(owed, 0);
        ex.sendRoyalties(TREASURY);
        assertEq(cur.balanceOf(TREASURY), owed);
        assertEq(ex.getRoyaltiesNumerator(TREASURY), 0);
    }

    function test_feeChangeAppliesToExistingExchange() external {
        address other = makeAddr("other");
        factory.setPlatformFee(other, 500);
        (uint256 cr, uint256 tr) = _reserves();
        uint256 cost = ex.getBuyPrice(5, cr, tr);
        _buy(5);
        assertEq(ex.getRoyaltiesNumerator(other), (cost * 500 / 10000) * 10000);
        assertEq(ex.getRoyaltiesNumerator(TREASURY), 0);
    }

    function test_zeroFeeTakesNothing() external {
        factory.setPlatformFee(address(0), 0);
        (uint256 cr, uint256 tr) = _reserves();
        uint256 cost = ex.getBuyPrice(5, cr, tr);
        uint256 paid = _buy(5);
        assertEq(paid, cost + cost * ROYALTY / 10000);
        assertEq(ex.getRoyaltiesNumerator(address(0)), 0);
    }

    function test_maxCurrencyIncludesFee() external {
        uint256 quote = ex.getPrice_currencyToToken(_one(ID), _one(5))[0];
        vm.prank(TRADER);
        vm.expectRevert();
        ex.buyTokens(_one(ID), _one(5), quote - 1, block.timestamp, TRADER);
        _buy(5);
    }

    function test_minCurrencyIncludesFee() external {
        uint256 quote = ex.getPrice_tokenToCurrency(_one(ID), _one(5))[0];
        vm.prank(TRADER);
        vm.expectRevert(bytes("NE20#8"));
        nft.safeBatchTransferFrom(
            TRADER, address(ex), _one(ID), _one(5), encodeSellTokens(TRADER, quote + 1, block.timestamp)
        );
    }

    // ---------- removed methods ----------

    function test_depositMethodRemoved() external {
        vm.prank(TRADER);
        vm.expectRevert(bytes("NE20#27"));
        nft.safeBatchTransferFrom(TRADER, address(ex), _one(ID), _one(1), abi.encode(bytes4(0xc8c323f9)));
    }

    // ---------- SafeERC20 ----------

    function test_noReturnCurrencyWorks() external {
        NoReturnToken t = new NoReturnToken();
        factory.createExchange(address(nft), address(t), LP_FEE);
        IExP e = IExP(factory.tokensToExchange(address(nft), address(t), LP_FEE));
        t.mint(LP, 1e24);
        vm.startPrank(LP);
        t.approve(address(e), type(uint256).max);
        nft.setApprovalForAll(address(e), true);
        nft.safeBatchTransferFrom(LP, address(e), _one(ID), _one(10), encodeAddLiquidity(_one(10e18), block.timestamp));
        e.buyTokens(_one(ID), _one(1), 1e21, block.timestamp, LP);
        vm.stopPrank();
        assertEq(e.balanceOf(LP, ID), 10e18);
    }

    function test_falseReturningCurrencyReverts() external {
        FalseToken t = new FalseToken();
        factory.createExchange(address(nft), address(t), LP_FEE);
        IExP e = IExP(factory.tokensToExchange(address(nft), address(t), LP_FEE));
        vm.prank(LP);
        nft.setApprovalForAll(address(e), true);
        vm.prank(LP);
        vm.expectRevert(bytes("SafeERC20: ERC20 operation did not succeed"));
        nft.safeBatchTransferFrom(LP, address(e), _one(ID), _one(10), encodeAddLiquidity(_one(10e18), block.timestamp));
    }

    /// audit 2026-12-11 P-1: removing liquidity sells a fraction of a token to the pool;
    /// that sale pays the platform fee like any other, and the exchange stays solvent
    function test_P1_roundedRemovalPaysPlatformFee() external {
        uint256 nftBefore = nft.balanceOf(TRADER, ID);
        vm.prank(TRADER);
        nft.safeBatchTransferFrom(
            TRADER, address(ex), _one(ID), _one(1), encodeAddLiquidity(_one(2e18), block.timestamp)
        );
        uint256 lp = ex.balanceOf(TRADER, ID);
        _removeAs(TRADER, lp * 99 / 100);
        _removeAs(TRADER, ex.balanceOf(TRADER, ID));
        assertEq(nft.balanceOf(TRADER, ID), nftBefore - 1); // the NFT was sold to the pool
        uint256 fee = ex.getRoyaltiesNumerator(TREASURY) / 10000;
        uint256 royalty = ex.getRoyaltiesNumerator(ARTIST) / 10000;
        assertGt(fee, 0);
        assertApproxEqAbs(fee * ROYALTY, royalty * FEE, ROYALTY); // fee is 1/5 of the 5% royalty
        (uint256 currencyReserve, ) = _reserves();
        assertGe(cur.balanceOf(address(ex)), currencyReserve + fee + royalty);
        // everyone can still leave
        _removeAs(LP, ex.balanceOf(LP, ID));
        ex.sendRoyalties(TREASURY);
        ex.sendRoyalties(ARTIST);
        assertEq(nft.balanceOf(address(ex), ID), 0);
    }

    /// P-1: the fee comes out of what the provider receives, not out of the other LPs
    function test_P1_feeComesOutOfProviderProceeds() external {
        vm.prank(TRADER);
        nft.safeBatchTransferFrom(
            TRADER, address(ex), _one(ID), _one(1), encodeAddLiquidity(_one(2e18), block.timestamp)
        );
        uint256 lp = ex.balanceOf(TRADER, ID);
        uint256 snap = vm.snapshot();
        factory.setPlatformFee(TREASURY, 0);
        uint256 before = cur.balanceOf(TRADER);
        _removeAs(TRADER, lp / 2);
        uint256 noFee = cur.balanceOf(TRADER) - before;
        (uint256 reserveNoFee, ) = _reserves();
        vm.revertTo(snap);
        before = cur.balanceOf(TRADER);
        _removeAs(TRADER, lp / 2);
        uint256 withFee = cur.balanceOf(TRADER) - before;
        (uint256 reserveWithFee, ) = _reserves();
        uint256 fee = ex.getRoyaltiesNumerator(TREASURY) / 10000;
        assertGt(fee, 0);
        assertApproxEqAbs(withFee + fee, noFee, 2); // the provider pays the fee
        assertApproxEqAbs(reserveWithFee, reserveNoFee, 2); // the other LPs do not
    }

    /// audit 2026-12-11 P-2: a currency that keeps part of a transfer is refused,
    /// otherwise the exchange would book more than it holds
    function test_P2_feeOnTransferCurrencyRefused() external {
        FeeOnTransferToken t = new FeeOnTransferToken();
        factory.createExchange(address(nft), address(t), LP_FEE);
        IExP e = IExP(factory.tokensToExchange(address(nft), address(t), LP_FEE));
        t.mockMint(LP, 1e24);
        vm.startPrank(LP);
        t.approve(address(e), type(uint256).max);
        nft.setApprovalForAll(address(e), true);
        vm.expectRevert(bytes("NE20#40"));
        nft.safeBatchTransferFrom(LP, address(e), _one(ID), _one(10), encodeAddLiquidity(_one(10e18), block.timestamp));
        vm.expectRevert(bytes("NE20#40"));
        e.buyTokens(_one(ID), _one(1), 1e21, block.timestamp, LP);
        vm.stopPrank();
    }

    function _removeAs(address who, uint256 lp) internal {
        vm.prank(who);
        ex.safeBatchTransferFrom(
            who, address(ex), _one(ID), _one(lp), encodeRemoveLiquidity(_one(0), _one(0), block.timestamp + 1)
        );
    }
}
