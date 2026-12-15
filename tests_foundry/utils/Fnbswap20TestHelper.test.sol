// SPDX-License-Identifier: Apache-2.0
// Modified by Fanbase (2026): renamed from Niftyswap20TestHelper.test.sol.
pragma solidity ^0.8.4;

import {IFnbswapExchange20} from "src/contracts/interfaces/IFnbswapExchange20.sol";
import {IERC1155} from "@0xsequence/erc-1155/contracts/interfaces/IERC1155.sol";

import {TestHelperBase} from "./TestHelperBase.test.sol";

abstract contract Fnbswap20TestHelper is TestHelperBase {
    //
    // Fnbswap20 data encodings
    //
    function encodeAddLiquidity(uint256[] memory maxCurrency, uint256 deadline)
        internal
        pure
        returns (bytes memory data)
    {
        // Fanbase M-1: no minimum currency (0 for every id)
        return encodeAddLiquidity(maxCurrency, new uint256[](maxCurrency.length), deadline);
    }

    // Fanbase M-1: add liquidity with a minimum currency amount per id
    function encodeAddLiquidity(uint256[] memory maxCurrency, uint256[] memory minCurrency, uint256 deadline)
        internal
        pure
        returns (bytes memory data)
    {
        return abi.encode(ADDLIQUIDITY20_SIG, IFnbswapExchange20.AddLiquidityObj(maxCurrency, deadline, minCurrency));
    }

    function encodeRemoveLiquidity(uint256[] memory minCurrency, uint256[] memory minToken, uint256 deadline)
        internal
        pure
        returns (bytes memory data)
    {
        return
            abi.encode(REMOVELIQUIDITY20_SIG, IFnbswapExchange20.RemoveLiquidityObj(minCurrency, minToken, deadline));
    }

    function encodeSellTokens(address recipient, uint256 minCurrency, uint256 deadline)
        internal
        pure
        returns (bytes memory data)
    {
        return abi.encode(SELLTOKENS20_SIG, IFnbswapExchange20.SellTokensObj(recipient, minCurrency, deadline));
    }
}
