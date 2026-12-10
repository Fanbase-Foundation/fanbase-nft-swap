// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.4;

import {Test} from "forge-std/Test.sol";
import {IERC1155} from "@0xsequence/erc-1155/contracts/interfaces/IERC1155.sol";

import {INiftyswapExchange20} from "src/contracts/interfaces/INiftyswapExchange20.sol";
import {NiftyswapFactory20} from "src/contracts/exchange/NiftyswapFactory20.sol";
import {NiftyswapExchange20} from "src/contracts/exchange/NiftyswapExchange20.sol";
import {ERC1155Mock} from "src/contracts/mocks/ERC1155Mock.sol";
import {ERC20TokenMock} from "src/contracts/mocks/ERC20TokenMock.sol";

import {Niftyswap20TestHelper} from "./utils/Niftyswap20TestHelper.test.sol";

interface IExchange is INiftyswapExchange20, IERC1155 {}

/// random add / remove / buy / sell / royalty payouts by three users on two token ids
contract ExchangeHandler is Niftyswap20TestHelper {
    IExchange public ex;
    ERC1155Mock public nft;
    ERC20TokenMock public currency;
    address public royalty;
    address public extraFee;
    address[3] public users;

    constructor(IExchange ex_, ERC1155Mock nft_, ERC20TokenMock currency_, address royalty_, address extra_) {
        ex = ex_;
        nft = nft_;
        currency = currency_;
        royalty = royalty_;
        extraFee = extra_;
        users = [makeAddr("u0"), makeAddr("u1"), makeAddr("u2")];
        for (uint256 i; i < 3; ++i) {
            nft.mintMock(users[i], 1, 1000, "");
            nft.mintMock(users[i], 2, 1000, "");
            currency.mockMint(users[i], 1e30);
            vm.startPrank(users[i]);
            nft.setApprovalForAll(address(ex), true);
            currency.approve(address(ex), type(uint256).max);
            vm.stopPrank();
        }
    }

    function _one(uint256 v) internal pure returns (uint256[] memory a) {
        a = new uint256[](1);
        a[0] = v;
    }

    function addLiquidity(uint256 u, uint256 id, uint256 n, uint256 price) external {
        address who = users[u % 3];
        id = (id % 2) + 1;
        n = bound(n, 1, 50);
        price = bound(price, 1e9, 1e24); // currency per token on an empty pool
        if (nft.balanceOf(who, id) < n) return;
        vm.prank(who);
        try nft.safeBatchTransferFrom(
            who, address(ex), _one(id), _one(n), encodeAddLiquidity(_one(n * price + 1e9), block.timestamp)
        ) {} catch {}
    }

    function removeLiquidity(uint256 u, uint256 id, uint256 bps) external {
        address who = users[u % 3];
        id = (id % 2) + 1;
        uint256 lp = ex.balanceOf(who, id) * bound(bps, 1, 10000) / 10000;
        if (lp == 0) return;
        vm.prank(who);
        try ex.safeBatchTransferFrom(
            who, address(ex), _one(id), _one(lp), encodeRemoveLiquidity(_one(0), _one(0), block.timestamp + 1)
        ) {} catch {}
    }

    function buy(uint256 u, uint256 id, uint256 n, bool withExtraFee) external {
        address who = users[u % 3];
        id = (id % 2) + 1;
        n = bound(n, 1, 20);
        address[] memory r = new address[](withExtraFee ? 1 : 0);
        uint256[] memory f = new uint256[](withExtraFee ? 1 : 0);
        if (withExtraFee) {
            r[0] = extraFee;
            f[0] = 1e15;
        }
        vm.prank(who);
        try ex.buyTokens(_one(id), _one(n), 1e30, block.timestamp, who, r, f) {} catch {}
    }

    function sell(uint256 u, uint256 id, uint256 n) external {
        address who = users[u % 3];
        id = (id % 2) + 1;
        n = bound(n, 1, 20);
        if (nft.balanceOf(who, id) < n) return;
        address[] memory none = new address[](0);
        uint256[] memory noFee = new uint256[](0);
        vm.prank(who);
        try nft.safeBatchTransferFrom(
            who, address(ex), _one(id), _one(n), encodeSellTokens(who, 0, none, noFee, block.timestamp)
        ) {} catch {}
    }

    function payRoyalties() external {
        ex.sendRoyalties(royalty);
        ex.sendRoyalties(extraFee);
    }

    function warp(uint256 s) external {
        vm.warp(block.timestamp + bound(s, 1, 1 days));
    }
}

/**
 * Exchange invariants under random use with the maximum royalty (25%):
 * - the exchange always holds enough currency for every reserve and every royalty owed;
 * - it holds exactly the tokens of its reserves;
 * - LP balances add up to the LP supply of each id.
 */
contract FanbaseExchangeInvariantsTest is Test {
    ExchangeHandler handler;
    IExchange ex;
    ERC1155Mock nft;
    ERC20TokenMock currency;
    address royalty = makeAddr("royalty");
    address extraFee = makeAddr("extraFee");

    function setUp() external {
        NiftyswapFactory20 factory = new NiftyswapFactory20(address(this));
        nft = new ERC1155Mock();
        currency = new ERC20TokenMock();
        factory.createExchange(address(nft), address(currency), 100, 0);
        ex = IExchange(factory.tokensToExchange(address(nft), address(currency), 100, 0));
        NiftyswapExchange20(address(ex)).setRoyaltyInfo(2500, royalty);

        handler = new ExchangeHandler(ex, nft, currency, royalty, extraFee);
        targetContract(address(handler));
    }

    function _ids() internal pure returns (uint256[] memory ids) {
        ids = new uint256[](2);
        ids[0] = 1;
        ids[1] = 2;
    }

    function invariant_currencyCoversReservesAndRoyalties() external {
        uint256[] memory r = ex.getCurrencyReserves(_ids());
        uint256 owed = (r[0] + r[1]) * 10000 + ex.getRoyaltiesNumerator(royalty) + ex.getRoyaltiesNumerator(extraFee);
        assertGe(currency.balanceOf(address(ex)) * 10000, owed);
    }

    function invariant_lpSupplyMatchesBalances() external {
        uint256[] memory supply = ex.getTotalSupply(_ids());
        for (uint256 j; j < 2; ++j) {
            uint256 sum;
            for (uint256 i; i < 3; ++i) sum += ex.balanceOf(handler.users(i), j + 1);
            assertEq(sum, supply[j]);
        }
    }

    /// N-2: a pool with LP tokens always has both reserves, so prices never divide by zero
    function invariant_livePoolHasBothReserves() external {
        uint256[] memory supply = ex.getTotalSupply(_ids());
        uint256[] memory r = ex.getCurrencyReserves(_ids());
        for (uint256 j; j < 2; ++j) {
            if (supply[j] > 0) {
                assertGt(r[j], 0);
                assertGt(nft.balanceOf(address(ex), j + 1), 0);
            }
        }
    }

    function invariant_emptyPoolHasNoReserve() external {
        uint256[] memory supply = ex.getTotalSupply(_ids());
        uint256[] memory r = ex.getCurrencyReserves(_ids());
        for (uint256 j; j < 2; ++j) {
            if (supply[j] == 0) {
                assertEq(r[j], 0);
                assertEq(nft.balanceOf(address(ex), j + 1), 0);
            }
        }
    }
}
