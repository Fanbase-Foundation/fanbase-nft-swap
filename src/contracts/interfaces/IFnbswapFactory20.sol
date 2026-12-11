// SPDX-License-Identifier: Apache-2.0
// Modified by Fanbase (2026): renamed from INiftyswapFactory20; one exchange per token, currency and LP fee (no instances);
// allowed LP fees; platform fee on trades.
pragma solidity ^0.8.4;

interface IFnbswapFactory20 {
    event NewExchange(address indexed token, address indexed currency, uint256 indexed lpFee, address exchange);

    event MetadataContractChanged(address indexed metadataContract);

    event LpFeeAllowed(uint256 indexed lpFee, bool allowed);

    event PlatformFeeChanged(address indexed recipient, uint256 fee);

    //
    // Functions
    //

    /**
     * @notice Creates a Fnbswap Exchange for given token contract
     * @param _token      The address of the ERC-1155 token contract
     * @param _currency   The address of the currency token contract
     * @param _lpFee      Fee that will go to LPs, one of the allowed values.
     * Number between 0 and 1000, where 10 is 1.0% and 100 is 10%.
     */
    function createExchange(address _token, address _currency, uint256 _lpFee) external;

    /**
     * @notice Return address of exchange for corresponding ERC-1155 token contract
     * @param _token      The address of the ERC-1155 token contract
     * @param _currency   The address of the currency token contract
     * @param _lpFee      Fee that will go to LPs.
     */
    function tokensToExchange(address _token, address _currency, uint256 _lpFee) external view returns (address);

    /**
     * @notice Returns array of exchanges for a given pair, one per LP fee
     * @param _token    The address of the ERC-1155 token contract
     * @param _currency The address of the ERC-20 token contract
     */
    function getPairExchanges(address _token, address _currency) external view returns (address[] memory);

    /**
     * @notice Whether exchanges can be created with this LP fee
     */
    function lpFeeAllowed(uint256 _lpFee) external view returns (bool);

    /**
     * @notice Platform fee taken on every buy and sell, in 1/10000 of the trade (100 is 1%)
     * @return recipient Address that can claim the platform fee from each exchange
     * @return fee       Fee per 10000
     */
    function platformFeeInfo() external view returns (address recipient, uint256 fee);
}
