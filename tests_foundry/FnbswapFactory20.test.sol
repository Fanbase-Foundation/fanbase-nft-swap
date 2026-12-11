// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.4;

import {FnbswapFactory20} from "src/contracts/exchange/FnbswapFactory20.sol";
import {ERC20TokenMock} from "src/contracts/mocks/ERC20TokenMock.sol";
import {ERC1155Mock} from "src/contracts/mocks/ERC1155Mock.sol";

import {Test} from "forge-std/Test.sol";

contract FnbswapFactory20Test is Test {
    // Events can't be imported
    event NewExchange(address indexed token, address indexed currency, uint256 indexed lpFee, address exchange);
    event LpFeeAllowed(uint256 indexed lpFee, bool allowed);
    event PlatformFeeChanged(address indexed recipient, uint256 fee);

    uint256 private constant LP_FEE = 30; // 3%

    FnbswapFactory20 private factory;
    address private erc20;
    address private erc1155;
    address private treasury = makeAddr("treasury");

    function setUp() external {
        factory = new FnbswapFactory20(address(this), treasury, 100);
        erc20 = address(new ERC20TokenMock());
        erc1155 = address(new ERC1155Mock());
    }

    //
    // createExchange
    //
    function test_createExchange_happyPath() external {
        vm.expectEmit(true, true, true, false);
        emit NewExchange(erc1155, erc20, LP_FEE, address(0));
        factory.createExchange(erc1155, erc20, LP_FEE);

        address ex = factory.tokensToExchange(erc1155, erc20, LP_FEE);
        assertFalse(ex == address(0));
    }

    function test_createExchange_alreadyCreated() external {
        factory.createExchange(erc1155, erc20, LP_FEE);

        vm.expectRevert("NF20#1");
        factory.createExchange(erc1155, erc20, LP_FEE);
    }

    function test_createExchange_revertOnZeroAddr() external {
        vm.expectRevert("NF20#3");
        factory.createExchange(address(0), erc20, LP_FEE);
        vm.expectRevert("NF20#3");
        factory.createExchange(erc1155, address(0), LP_FEE);
    }

    // Fanbase: an address without code cannot be the token or the currency
    function test_createExchange_revertOnNotContract() external {
        address eoa = makeAddr("eoa");
        vm.expectRevert("NF20#3");
        factory.createExchange(eoa, erc20, LP_FEE);
        vm.expectRevert("NF20#3");
        factory.createExchange(erc1155, eoa, LP_FEE);
    }

    // Fanbase: only allowed LP fees, 0.5%, 1% and 3% at deploy
    function test_createExchange_onlyAllowedLpFee() external {
        assertTrue(factory.lpFeeAllowed(5));
        assertTrue(factory.lpFeeAllowed(10));
        assertTrue(factory.lpFeeAllowed(30));
        vm.expectRevert("NF20#2");
        factory.createExchange(erc1155, erc20, 20);
        vm.expectRevert("NF20#2");
        factory.createExchange(erc1155, erc20, 1001);
    }

    function test_setLpFeeAllowed() external {
        vm.expectEmit(true, false, false, true);
        emit LpFeeAllowed(100, true);
        factory.setLpFeeAllowed(100, true);
        factory.createExchange(erc1155, erc20, 100);

        factory.setLpFeeAllowed(30, false);
        vm.expectRevert("NF20#2");
        factory.createExchange(erc1155, erc20, 30);
    }

    function test_setLpFeeAllowed_capAndOwner() external {
        vm.expectRevert("NF20#4");
        factory.setLpFeeAllowed(101, true);

        vm.prank(makeAddr("stranger"));
        vm.expectRevert();
        factory.setLpFeeAllowed(20, true);
    }

    //
    // Platform fee
    //
    function test_platformFee_setAtDeploy() external {
        (address r, uint256 f) = factory.platformFeeInfo();
        assertEq(r, treasury);
        assertEq(f, 100);
    }

    function test_setPlatformFee() external {
        address other = makeAddr("other");
        vm.expectEmit(true, false, false, true);
        emit PlatformFeeChanged(other, 500);
        factory.setPlatformFee(other, 500);
        (address r, uint256 f) = factory.platformFeeInfo();
        assertEq(r, other);
        assertEq(f, 500);

        factory.setPlatformFee(address(0), 0);
        (r, f) = factory.platformFeeInfo();
        assertEq(r, address(0));
        assertEq(f, 0);
    }

    function test_setPlatformFee_limits() external {
        vm.expectRevert("NF20#5");
        factory.setPlatformFee(treasury, 501);
        vm.expectRevert("NF20#6");
        factory.setPlatformFee(address(0), 100);
        vm.expectRevert("NF20#5");
        new FnbswapFactory20(address(this), treasury, 501);
        vm.expectRevert("NF20#6");
        new FnbswapFactory20(address(this), address(0), 100);

        vm.prank(makeAddr("stranger"));
        vm.expectRevert();
        factory.setPlatformFee(treasury, 0);
    }

    //
    // getPairExchanges
    //
    function test_getPairExchanges_returnsArray() external {
        factory.createExchange(erc1155, erc20, 30);
        factory.createExchange(erc1155, erc20, 5);
        factory.createExchange(erc1155, erc20, 10);

        address[] memory result = factory.getPairExchanges(erc1155, erc20);

        assertEq(result.length, 3);
        assertEq(result[0], factory.tokensToExchange(erc1155, erc20, 30));
        assertEq(result[1], factory.tokensToExchange(erc1155, erc20, 5));
        assertEq(result[2], factory.tokensToExchange(erc1155, erc20, 10));
    }
}
