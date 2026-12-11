// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.4;

import {IERC1155} from "@0xsequence/erc-1155/contracts/interfaces/IERC1155.sol";

import {IFnbswapExchange20} from "src/contracts/interfaces/IFnbswapExchange20.sol";
import {FnbswapFactory20} from "src/contracts/exchange/FnbswapFactory20.sol";
import {FnbswapExchange20} from "src/contracts/exchange/FnbswapExchange20.sol";
import {ERC1155Mock} from "src/contracts/mocks/ERC1155Mock.sol";
import {ERC20TokenMock} from "src/contracts/mocks/ERC20TokenMock.sol";

import {Fnbswap20TestHelper} from "./utils/Fnbswap20TestHelper.test.sol";

interface IERC1155Exchange is IFnbswapExchange20, IERC1155 {}

/**
 * Fanbase F-1: when liquidity is removed with a fractional token share, the
 * exchange sells that fraction and pays a royalty on it. Upstream credited the
 * royalty but left it in the currency reserve, so the same currency was owed
 * twice and the last LP to leave could not withdraw.
 */
contract FanbaseRoyaltySolvencyTest is Fnbswap20TestHelper {
    uint256 private constant LP_FEE = 100;
    uint256 private constant MAX_ROYALTY = 2500; // 25%, the exchange maximum
    uint256 private constant ID = 1;
    uint256 private constant ID2 = 2;

    address private immutable ROYALTY = makeAddr("ROYALTY");
    address private immutable LP2 = makeAddr("LP2");

    FnbswapFactory20 private factory;
    IERC1155Exchange private exchange;
    ERC1155Mock private nft;
    ERC20TokenMock private currency;

    function setUp() external {
        factory = new FnbswapFactory20(address(this), address(0), 0);
        factory.setLpFeeAllowed(100, true); // upstream tests use a 10% LP fee
        nft = new ERC1155Mock();
        currency = new ERC20TokenMock();
        factory.createExchange(address(nft), address(currency), LP_FEE);
        exchange = IERC1155Exchange(factory.tokensToExchange(address(nft), address(currency), LP_FEE));
        FnbswapExchange20(address(exchange)).setRoyaltyInfo(MAX_ROYALTY, ROYALTY);

        address[3] memory users = [OPERATOR, USER, LP2];
        for (uint256 i; i < users.length; ++i) {
            nft.mintMock(users[i], ID, 1000, "");
            nft.mintMock(users[i], ID2, 1000, "");
            currency.mockMint(users[i], 1e30);
            vm.startPrank(users[i]);
            nft.setApprovalForAll(address(exchange), true);
            currency.approve(address(exchange), type(uint256).max);
            vm.stopPrank();
        }
    }

    // ---------- helpers ----------

    function _one(uint256 v) internal pure returns (uint256[] memory a) {
        a = new uint256[](1);
        a[0] = v;
    }

    function _add(address who, uint256 id, uint256 tokens, uint256 maxCurrency) internal {
        vm.prank(who);
        nft.safeBatchTransferFrom(
            who, address(exchange), _one(id), _one(tokens), encodeAddLiquidity(_one(maxCurrency), block.timestamp)
        );
    }

    function _remove(address who, uint256 id, uint256 lp) internal {
        vm.prank(who);
        exchange.safeBatchTransferFrom(
            who, address(exchange), _one(id), _one(lp), encodeRemoveLiquidity(_one(0), _one(0), block.timestamp + 1)
        );
    }

    /// currency held must cover both reserves plus every royalty owed
    function _assertSolvent() internal {
        uint256[] memory ids = new uint256[](2);
        ids[0] = ID;
        ids[1] = ID2;
        uint256[] memory r = exchange.getCurrencyReserves(ids);
        uint256 owedNumerator = (r[0] + r[1]) * 10000 + exchange.getRoyaltiesNumerator(ROYALTY);
        assertGe(currency.balanceOf(address(exchange)) * 10000, owedNumerator, "exchange is insolvent");
    }

    function _exitAll() internal {
        address[3] memory users = [OPERATOR, USER, LP2];
        uint256[2] memory ids = [ID, ID2];
        for (uint256 i; i < users.length; ++i) {
            for (uint256 j; j < ids.length; ++j) {
                uint256 lp = exchange.balanceOf(users[i], ids[j]);
                if (lp > 0) _remove(users[i], ids[j], lp);
            }
        }
        exchange.sendRoyalties(ROYALTY);
    }

    // ---------- tests ----------

    function test_F1_fractionalRemovalKeepsExchangeSolvent() external {
        _add(OPERATOR, ID, 2, 2000e18);
        _add(USER, ID, 1, 2000e18);

        // remove liquidity worth 1.5 tokens: half a token is sold to the pool with a royalty
        _remove(OPERATOR, ID, exchange.balanceOf(OPERATOR, ID) * 3 / 4);
        assertGt(exchange.getRoyaltiesNumerator(ROYALTY), 0, "royalty was charged");
        _assertSolvent();
    }

    function test_F1_lpOfAnotherIdCanAlwaysWithdraw() external {
        // LP2 provides liquidity for a different id in the same exchange
        _add(LP2, ID2, 1, 1000e18);

        _add(OPERATOR, ID, 2, 2000e18);
        _add(USER, ID, 1, 2000e18);
        for (uint256 k; k < 10; ++k) {
            _add(OPERATOR, ID, 2, 1e30);
            _remove(OPERATOR, ID, exchange.balanceOf(OPERATOR, ID) * 3 / 4);
            _assertSolvent();
        }

        // everyone leaves; the last withdrawal must not revert
        _exitAll();
        assertEq(nft.balanceOf(LP2, ID2), 1000);
        assertGe(currency.balanceOf(address(exchange)), 0);
    }

    function testFuzz_F1_solventUnderRandomRemovals(uint16[8] memory parts, uint8[8] memory adds) external {
        _add(OPERATOR, ID, 3, 3000e18);
        _add(USER, ID, 2, 1e30);
        _add(LP2, ID2, 2, 2000e18);
        for (uint256 k; k < parts.length; ++k) {
            address who = k % 2 == 0 ? OPERATOR : USER;
            uint256 n = bound(adds[k], 0, 3);
            if (n > 0) _add(who, ID, n, 1e30);
            uint256 lp = exchange.balanceOf(who, ID);
            uint256 part = lp * bound(parts[k], 1, 9999) / 10000;
            if (part > 0) _remove(who, ID, part);
            _assertSolvent();
        }
        _exitAll();
    }
}
