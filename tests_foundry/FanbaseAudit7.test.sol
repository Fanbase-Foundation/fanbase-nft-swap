// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.4;

import {IERC1155} from "@0xsequence/erc-1155/contracts/interfaces/IERC1155.sol";
import {INiftyswapExchange20} from "src/contracts/interfaces/INiftyswapExchange20.sol";
import {NiftyswapFactory20} from "src/contracts/exchange/NiftyswapFactory20.sol";
import {ERC1155Mock} from "src/contracts/mocks/ERC1155Mock.sol";
import {ERC20TokenMock} from "src/contracts/mocks/ERC20TokenMock.sol";
import {Niftyswap20TestHelper} from "./utils/Niftyswap20TestHelper.test.sol";

interface IEx is INiftyswapExchange20, IERC1155 {}

/**
 * Fanbase second audit round (2026-12) findings in upstream Niftyswap Exchange20:
 * A-1 removing liquidity overflowed in large pools (the rounding trade multiplies reserves by the LP supply);
 * A-2 an ERC-1155 operator of the owner could add liquidity in the owner's name and spend the owner's currency.
 */
contract FanbaseAudit7Test is Niftyswap20TestHelper {
    uint256 constant ID = 1;
    address immutable LP1 = makeAddr("LP1");
    address immutable LP2 = makeAddr("LP2");
    address immutable TRADER = makeAddr("TRADER");
    address immutable VICTIM = makeAddr("VICTIM");
    address immutable ATTACKER = makeAddr("ATTACKER");

    NiftyswapFactory20 factory;
    IEx ex;
    ERC1155Mock nft;
    ERC20TokenMock cur;

    function setUp() external {
        factory = new NiftyswapFactory20(address(this));
        nft = new ERC1155Mock();
        cur = new ERC20TokenMock();
        factory.createExchange(address(nft), address(cur), 10, 0); // 1% LP fee
        ex = IEx(factory.tokensToExchange(address(nft), address(cur), 10, 0));
        address[5] memory u = [LP1, LP2, TRADER, VICTIM, ATTACKER];
        for (uint256 i; i < u.length; ++i) {
            vm.startPrank(u[i]);
            nft.setApprovalForAll(address(ex), true);
            cur.approve(address(ex), type(uint256).max);
            vm.stopPrank();
        }
    }

    function _one(uint256 v) internal pure returns (uint256[] memory a) {
        a = new uint256[](1);
        a[0] = v;
    }

    function _add(address who, uint256 tokens, uint256 maxCurrency) internal {
        vm.prank(who);
        nft.safeBatchTransferFrom(
            who, address(ex), _one(ID), _one(tokens), encodeAddLiquidity(_one(maxCurrency), block.timestamp)
        );
    }

    function _remove(address who, uint256 lp) internal {
        vm.prank(who);
        ex.safeBatchTransferFrom(
            who, address(ex), _one(ID), _one(lp), encodeRemoveLiquidity(_one(0), _one(0), block.timestamp + 1)
        );
    }

    // 1000 NFTs against `c` wei of currency, a second LP, one trade
    function _setupPool(uint256 c) internal {
        nft.mintMock(LP1, ID, 1000, "");
        nft.mintMock(LP2, ID, 10, "");
        cur.mockMint(LP1, c);
        cur.mockMint(LP2, c);
        cur.mockMint(TRADER, c);
        _add(LP1, 1000, c);
        _add(LP2, 7, c);
        vm.prank(TRADER);
        ex.buyTokens(_one(ID), _one(3), c, block.timestamp, TRADER, new address[](0), new uint256[](0));
    }

    function _checkEveryoneCanLeave(uint256 c) internal {
        _setupPool(c);
        uint256 lp1 = ex.balanceOf(LP1, ID);
        // many partial removals of different sizes
        for (uint256 k = 1; k <= 100; ++k) {
            uint256 snap = vm.snapshot();
            _remove(LP1, (lp1 * k) / 101);
            vm.revertTo(snap);
        }
        _remove(LP2, ex.balanceOf(LP2, ID) / 2);
        _remove(LP2, ex.balanceOf(LP2, ID));
        _remove(LP1, lp1);
        assertEq(ex.getTotalSupply(_one(ID))[0], 0);
        assertEq(ex.getCurrencyReserves(_one(ID))[0], 0);
        assertEq(nft.balanceOf(address(ex), ID), 0);
    }

    // ---------- A-1 ----------

    function test_A1_largePoolLiquidityCanBeRemoved() external {
        _checkEveryoneCanLeave(1e25); // 10M currency units: overflowed before the fix
    }

    function test_A1_hugePoolLiquidityCanBeRemoved() external {
        _checkEveryoneCanLeave(1e33); // 1e15 currency units
    }

    function test_A1_smallPoolUnchanged() external {
        _checkEveryoneCanLeave(1e24);
    }

    /// the fixed rounding trade gives exactly what the original formula gives where it did not overflow
    function testFuzz_A1_sameResultAsBefore(uint256 s, uint256 vT, uint256 vC, uint256 L) external {
        L = bound(L, 2, 1e24);
        s = bound(s, 1, L - 1);
        vT = bound(vT, 1, 1e6) * L;
        vC = bound(vC, 1, 1e24) * L;
        uint256 sf = s * 990;
        uint256 expected = (sf * vC) / (vT * 1000 + sf); // overflow-free in this range
        assertEq(ex.getSellPrice(s, vT, vC), expected);
    }

    // ---------- A-2 ----------

    function test_A2_operatorCannotAddLiquidityForOwner() external {
        cur.mockMint(VICTIM, 1000e18);
        nft.mintMock(VICTIM, 7, 1, "");
        vm.prank(VICTIM);
        nft.setApprovalForAll(ATTACKER, true); // e.g. a marketplace operator; no currency approval to it

        vm.prank(ATTACKER);
        vm.expectRevert(bytes("NE20#36"));
        nft.safeBatchTransferFrom(
            VICTIM, address(ex), _one(7), _one(1), encodeAddLiquidity(_one(1000e18), block.timestamp)
        );
        assertEq(cur.balanceOf(VICTIM), 1000e18);
    }

    function test_A2_ownerStillAddsLiquidity() external {
        cur.mockMint(VICTIM, 1000e18);
        nft.mintMock(VICTIM, 7, 1, "");
        vm.prank(VICTIM);
        nft.safeBatchTransferFrom(
            VICTIM, address(ex), _one(7), _one(1), encodeAddLiquidity(_one(100e18), block.timestamp)
        );
        assertEq(ex.balanceOf(VICTIM, 7), 100e18);
    }
}
