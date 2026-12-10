// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.4;

import {IERC1155} from "@0xsequence/erc-1155/contracts/interfaces/IERC1155.sol";
import {INiftyswapExchange20} from "src/contracts/interfaces/INiftyswapExchange20.sol";
import {NiftyswapFactory20} from "src/contracts/exchange/NiftyswapFactory20.sol";
import {NiftyswapExchange20} from "src/contracts/exchange/NiftyswapExchange20.sol";
import {ERC1155Mock} from "src/contracts/mocks/ERC1155Mock.sol";
import {ERC1155RoyaltyMock} from "src/contracts/mocks/ERC1155RoyaltyMock.sol";
import {ERC20TokenMock} from "src/contracts/mocks/ERC20TokenMock.sol";
import {Niftyswap20TestHelper} from "./utils/Niftyswap20TestHelper.test.sol";

interface IEx is INiftyswapExchange20, IERC1155 {}

/**
 * Fanbase audit 2026-12 findings in upstream Niftyswap Exchange20:
 * N-1 adding liquidity had no lower bound (sandwich, 0 LP minted);
 * N-2 a removal could leave LP supply with a zero currency reserve, bricking the pool;
 * N-3 royalties credited to address(0) were stuck forever.
 */
contract FanbaseAuditFixesTest is Niftyswap20TestHelper {
    uint256 constant LP_FEE = 10; // 1%
    uint256 constant ID = 1;
    address immutable ATTACKER = makeAddr("ATTACKER");
    address immutable VICTIM = makeAddr("VICTIM");
    address immutable HONEST = makeAddr("HONEST");

    NiftyswapFactory20 factory;
    IEx ex;
    ERC1155Mock nft;
    ERC20TokenMock cur;

    function setUp() external {
        factory = new NiftyswapFactory20(address(this));
        nft = new ERC1155Mock();
        cur = new ERC20TokenMock();
        factory.createExchange(address(nft), address(cur), LP_FEE, 0);
        ex = IEx(factory.tokensToExchange(address(nft), address(cur), LP_FEE, 0));
        address[3] memory u = [ATTACKER, VICTIM, HONEST];
        for (uint256 i; i < 3; ++i) {
            nft.mintMock(u[i], ID, 1_000_000, "");
            cur.mockMint(u[i], 1e30);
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

    function _add(address who, uint256 tokens, uint256 maxCurrency, uint256 minLp) internal {
        vm.prank(who);
        nft.safeBatchTransferFrom(
            who, address(ex), _one(ID), _one(tokens),
            encodeAddLiquidity(_one(maxCurrency), _one(minLp), block.timestamp)
        );
    }

    function _remove(address who, uint256 lp) internal {
        vm.prank(who);
        ex.safeBatchTransferFrom(
            who, address(ex), _one(ID), _one(lp), encodeRemoveLiquidity(_one(0), _one(0), block.timestamp + 1)
        );
    }

    function _sell(address who, uint256 tokens) internal {
        vm.prank(who);
        nft.safeBatchTransferFrom(
            who, address(ex), _one(ID), _one(tokens),
            encodeSellTokens(who, 0, new address[](0), new uint256[](0), block.timestamp)
        );
    }

    // ---------- N-1 ----------

    function test_N1_minLiquidityStopsSandwich() external {
        _add(HONEST, 10, 1000e18, 0); // about 100e18 per token, LP supply 1000e18
        // the victim expects about 1000e18 LP for 10 tokens and accepts 1% less
        _sell(ATTACKER, 90); // front-run crashes the price
        vm.expectRevert(bytes("NE20#33"));
        _add(VICTIM, 10, 1010e18, 990e18);
    }

    function test_N1_addAtFairPriceStillWorks() external {
        _add(HONEST, 10, 1000e18, 0);
        _add(VICTIM, 10, 1010e18, 990e18);
        assertGe(ex.balanceOf(VICTIM, ID), 990e18);
    }

    function test_N1_zeroLiquidityNeverMinted() external {
        _add(ATTACKER, 1, 1000, 0);
        _sell(ATTACKER, 100_000); // currency reserve pushed to a few wei
        // depositing one token is now worth less than one LP unit
        vm.expectRevert(bytes("NE20#33"));
        _add(VICTIM, 1, 1e18, 0);
    }

    // ---------- N-2 ----------

    function test_N2_cannotEmptyCurrencyReserveWhileLiquidityRemains() external {
        _add(ATTACKER, 1, 1000, 0);
        _sell(ATTACKER, 3);
        vm.expectRevert(bytes("NE20#34"));
        _remove(ATTACKER, 999);
    }

    function test_N2_fullExitStillWorks() external {
        _add(ATTACKER, 1, 1000, 0);
        _sell(ATTACKER, 3);
        _remove(ATTACKER, 1000);
        assertEq(ex.getTotalSupply(_one(ID))[0], 0);
        assertEq(ex.getCurrencyReserves(_one(ID))[0], 0);
        // the pool can be seeded again
        _add(HONEST, 10, 1000e18, 0);
    }

    // ---------- N-3 ----------

    function test_N3_zeroRoyaltyRecipientRejected() external {
        NiftyswapExchange20 e = NiftyswapExchange20(address(ex));
        vm.expectRevert(bytes("NE20#35"));
        e.setRoyaltyInfo(100, address(0));
        // switching royalty off without a recipient is fine
        e.setRoyaltyInfo(0, address(0));
    }

    function test_N3_erc2981ZeroRecipientCreditsNothing() external {
        ERC1155RoyaltyMock rnft = new ERC1155RoyaltyMock();
        rnft.setFee(1000); // 10% to address(0)
        factory.createExchange(address(rnft), address(cur), LP_FEE, 0);
        IEx rex = IEx(factory.tokensToExchange(address(rnft), address(cur), LP_FEE, 0));
        rnft.mintMock(HONEST, ID, 100, "");
        vm.startPrank(HONEST);
        rnft.setApprovalForAll(address(rex), true);
        cur.approve(address(rex), type(uint256).max);
        rnft.safeBatchTransferFrom(
            HONEST, address(rex), _one(ID), _one(50),
            encodeAddLiquidity(_one(5000e18), _one(0), block.timestamp)
        );
        rex.buyTokens(_one(ID), _one(5), 1e24, block.timestamp, HONEST, new address[](0), new uint256[](0));
        vm.stopPrank();
        assertEq(rex.getRoyaltiesNumerator(address(0)), 0);
    }
}
