// SPDX-License-Identifier: Apache-2.0
// Modified by Fanbase (2026): only the constants of the exchange with an ERC-20 currency are kept.
pragma solidity ^0.8.4;

contract Constants {
    // Fnbswap Exchange 20
    bytes4 internal constant SELLTOKENS20_SIG = 0xade79c7a;
    bytes4 internal constant ADDLIQUIDITY20_SIG = 0x82da2b73;
    bytes4 internal constant REMOVELIQUIDITY20_SIG = 0x5c0bf259;
}
