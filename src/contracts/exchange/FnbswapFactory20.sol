// SPDX-License-Identifier: Apache-2.0
// Modified by Fanbase (2026): renamed from NiftyswapFactory20;
// - one exchange per token, currency and LP fee, like Uniswap pairs (no instances);
// - only allowed LP fees, like Uniswap V3 fee tiers: 0.5%, 1% and 3% at deploy, the owner can allow
//   others up to 10%; before, any fee up to 100% was accepted (trap exchanges);
// - the token and the currency must be contracts, so no fake deposits into a currency that does not exist yet;
// - platform fee on trades, set by the owner up to 5%, claimed like a royalty.
pragma solidity ^0.8.4;

import {FnbswapExchange20} from "./FnbswapExchange20.sol";
import {Ownable} from "../utils/Ownable.sol";
import {IFnbswapFactory20} from "../interfaces/IFnbswapFactory20.sol";
import {IDelegatedERC1155Metadata, IERC1155Metadata} from "../interfaces/IDelegatedERC1155Metadata.sol";

contract FnbswapFactory20 is IFnbswapFactory20, Ownable, IDelegatedERC1155Metadata {
    uint256 public constant MAX_LP_FEE = 100; // 10%, per 1000
    uint256 public constant MAX_PLATFORM_FEE = 500; // 5%, per 10000

    // tokensToExchange[erc1155_token_address][currency_address][lp_fee]
    mapping(address => mapping(address => mapping(uint256 => address))) public override tokensToExchange;
    mapping(address => mapping(address => address[])) internal pairExchanges;
    mapping(uint256 => bool) public override lpFeeAllowed;

    address internal platformFeeRecipient;
    uint256 internal platformFee;

    // Metadata implementation
    IERC1155Metadata internal metadataContract; // address of the ERC-1155 Metadata contract

    /**
     * @notice Will set the initial Fnbswap admin, the allowed LP fees and the platform fee
     * @param _admin                Address of the initial fnbswap admin to set as Owner
     * @param _platformFeeRecipient Address that receives the platform fee
     * @param _platformFee          Platform fee per 10000 (100 is 1%)
     */
    constructor(address _admin, address _platformFeeRecipient, uint256 _platformFee) Ownable(_admin) {
        _allowLpFee(5, true);
        _allowLpFee(10, true);
        _allowLpFee(30, true);
        _setPlatformFee(_platformFeeRecipient, _platformFee);
    }

    //
    // Functions
    //

    /**
     * @notice Creates a Fnbswap Exchange for given token contract
     * @param _token    The address of the ERC-1155 token contract
     * @param _currency The address of the ERC-20 token contract
     * @param _lpFee    Fee that will go to LPs, one of the allowed values.
     * Number between 0 and 1000, where 10 is 1.0% and 100 is 10%.
     */
    function createExchange(address _token, address _currency, uint256 _lpFee) public override {
        require(tokensToExchange[_token][_currency][_lpFee] == address(0x0), "NF20#1"); // FnbswapFactory20#createExchange: EXCHANGE_ALREADY_CREATED
        require(lpFeeAllowed[_lpFee], "NF20#2"); // FnbswapFactory20#createExchange: LP_FEE_NOT_ALLOWED
        require(_token.code.length > 0 && _currency.code.length > 0, "NF20#3"); // FnbswapFactory20#createExchange: NOT_A_CONTRACT

        // Create new exchange contract
        FnbswapExchange20 exchange = new FnbswapExchange20(_token, _currency, _lpFee);

        // Store exchange and token addresses
        tokensToExchange[_token][_currency][_lpFee] = address(exchange);
        pairExchanges[_token][_currency].push(address(exchange));

        // Emit event
        emit NewExchange(_token, _currency, _lpFee, address(exchange));
    }

    /**
     * @notice Returns array of exchanges for a given pair, one per LP fee
     * @param _token    The address of the ERC-1155 token contract
     * @param _currency The address of the ERC-20 token contract
     */
    function getPairExchanges(address _token, address _currency) public view override returns (address[] memory) {
        return pairExchanges[_token][_currency];
    }

    //
    // Fees
    //

    /**
     * @notice Allows or forbids an LP fee for new exchanges. Existing exchanges keep their fee.
     * @param _lpFee   LP fee per 1000, at most MAX_LP_FEE
     * @param _allowed Whether new exchanges can use it
     */
    function setLpFeeAllowed(uint256 _lpFee, bool _allowed) external onlyOwner {
        _allowLpFee(_lpFee, _allowed);
    }

    /**
     * @notice Changes the platform fee for all exchanges of this factory
     * @param _recipient Address that receives the platform fee
     * @param _fee       Fee per 10000 (100 is 1%), at most MAX_PLATFORM_FEE
     */
    function setPlatformFee(address _recipient, uint256 _fee) external onlyOwner {
        _setPlatformFee(_recipient, _fee);
    }

    function platformFeeInfo() external view override returns (address recipient, uint256 fee) {
        return (platformFeeRecipient, platformFee);
    }

    function _allowLpFee(uint256 _lpFee, bool _allowed) internal {
        require(_lpFee <= MAX_LP_FEE, "NF20#4"); // FnbswapFactory20#setLpFeeAllowed: LP_FEE_TOO_HIGH
        lpFeeAllowed[_lpFee] = _allowed;
        emit LpFeeAllowed(_lpFee, _allowed);
    }

    function _setPlatformFee(address _recipient, uint256 _fee) internal {
        require(_fee <= MAX_PLATFORM_FEE, "NF20#5"); // FnbswapFactory20#setPlatformFee: FEE_TOO_HIGH
        require(_fee == 0 || _recipient != address(0), "NF20#6"); // FnbswapFactory20#setPlatformFee: INVALID_RECIPIENT
        platformFeeRecipient = _recipient;
        platformFee = _fee;
        emit PlatformFeeChanged(_recipient, _fee);
    }

    //
    // Metadata Functions
    //

    /**
     * @notice Changes the implementation of the ERC-1155 Metadata contract
     * @dev This function changes the implementation for all child exchanges of the factory
     * @param _contract The address of the ERC-1155 Metadata contract
     */
    function setMetadataContract(IERC1155Metadata _contract) external onlyOwner {
        emit MetadataContractChanged(address(_contract));
        metadataContract = _contract;
    }

    /**
     * @notice Returns the address of the ERC-1155 Metadata contract
     */
    function metadataProvider() external view override returns (IERC1155Metadata) {
        return metadataContract;
    }
}
