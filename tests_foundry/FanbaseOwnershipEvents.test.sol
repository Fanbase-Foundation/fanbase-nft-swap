// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.4;

import {Test} from "forge-std/Test.sol";

import {NiftyswapFactory20} from "src/contracts/exchange/NiftyswapFactory20.sol";
import {NiftyswapExchange20} from "src/contracts/exchange/NiftyswapExchange20.sol";
import {ERC1155Mock} from "src/contracts/mocks/ERC1155Mock.sol";
import {ERC20TokenMock} from "src/contracts/mocks/ERC20TokenMock.sol";

/**
 * Fanbase F-3: ownership events reported the new owner (or parent) as the
 * previous one, because the state was written before the event. Monitoring
 * of admin changes (Timelock hand-over) relies on these events.
 */
contract FanbaseOwnershipEventsTest is Test {
    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);
    event ParentOwnerChanged(address indexed previousParent, address indexed newParent);

    NiftyswapFactory20 private factory;
    NiftyswapExchange20 private exchange;

    function setUp() external {
        factory = new NiftyswapFactory20(address(this));
        ERC1155Mock nft = new ERC1155Mock();
        ERC20TokenMock currency = new ERC20TokenMock();
        factory.createExchange(address(nft), address(currency), 100, 0);
        exchange = NiftyswapExchange20(factory.tokensToExchange(address(nft), address(currency), 100, 0));
    }

    function test_F3_factoryOwnershipEventHasPreviousOwner() external {
        address timelock = makeAddr("timelock");
        vm.expectEmit(true, true, false, false, address(factory));
        emit OwnershipTransferred(address(this), timelock);
        factory.transferOwnership(timelock);
        assertEq(factory.getOwner(), timelock);
        // the exchange admin follows the factory owner
        assertEq(exchange.getOwner(), timelock);
    }

    function test_F3_exchangeParentEventHasPreviousParent() external {
        address newParent = address(new NiftyswapFactory20(address(this)));
        vm.expectEmit(true, true, false, false, address(exchange));
        emit ParentOwnerChanged(address(factory), newParent);
        exchange.changeOwnableParent(newParent);
    }
}
