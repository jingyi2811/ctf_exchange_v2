// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.34;

import { Test } from "@forge-std/src/Test.sol";
import { Ownable } from "@solady/src/auth/Ownable.sol";
import { Initializable } from "@solady/src/utils/Initializable.sol";
import { LibClone } from "@solady/src/utils/LibClone.sol";

import { CollateralToken } from "@ctf-exchange-v2/src/collateral/CollateralToken.sol";
import { CollateralErrors } from "@ctf-exchange-v2/src/collateral/abstract/CollateralErrors.sol";

import { MockERC20 } from "./mocks/MockERC20.sol";

contract CollateralTokenTest is Test {
    uint256 internal constant AMOUNT = 100e6;

    MockERC20 internal usdc;
    MockERC20 internal usdce;
    CollateralToken internal pusd;

    address internal owner = makeAddr("owner");
    address internal vault = makeAddr("vault");
    address internal minter = makeAddr("minter");
    address internal wrapper = makeAddr("wrapper");
    address internal alice = makeAddr("alice");

    function setUp() public {
        usdc = new MockERC20();
        usdce = new MockERC20();

        address implementation = address(new CollateralToken(address(usdc), address(usdce), vault));
        pusd = CollateralToken(LibClone.deployERC1967(implementation));
        pusd.initialize(owner);

        vm.startPrank(owner);
        pusd.addMinter(minter);
        pusd.addWrapper(wrapper);
        vm.stopPrank();

        vm.startPrank(vault);
        usdc.approve(address(pusd), type(uint256).max);
        usdce.approve(address(pusd), type(uint256).max);
        vm.stopPrank();
    }

    function test_wrap_sendsUsdc() public {
        usdc.mint(address(pusd), AMOUNT); // send USDC first

        vm.prank(wrapper);
        pusd.wrap(address(usdc), alice, AMOUNT, address(0), ""); // no callback

        assertEq(usdc.balanceOf(vault), AMOUNT);
        assertEq(pusd.balanceOf(alice), AMOUNT);
    }

    function test_wrap_sendsUsdce() public {
        usdce.mint(address(pusd), AMOUNT); // send USDC.e first

        vm.prank(wrapper);
        pusd.wrap(address(usdce), alice, AMOUNT, address(0), "");

        assertEq(usdce.balanceOf(vault), AMOUNT);
        assertEq(pusd.balanceOf(alice), AMOUNT);
    }

    function test_unwrap_returnsUsdc() public {
        // setup: alice has pUSD, vault has USDC
        usdc.mint(address(pusd), AMOUNT);
        vm.prank(wrapper);
        pusd.wrap(address(usdc), alice, AMOUNT, address(0), "");

        vm.prank(alice);
        pusd.transfer(address(pusd), AMOUNT); // send pUSD first

        vm.prank(wrapper);
        pusd.unwrap(address(usdc), alice, AMOUNT, address(0), "");

        assertEq(usdc.balanceOf(alice), AMOUNT); // alice got USDC back
        assertEq(usdc.balanceOf(vault), 0);
        assertEq(pusd.totalSupply(), 0); // pUSD burned
    }

    function test_unwrap_returnsUsdce() public {
        usdce.mint(address(pusd), AMOUNT);
        vm.prank(wrapper);
        pusd.wrap(address(usdce), alice, AMOUNT, address(0), "");

        vm.prank(alice);
        pusd.transfer(address(pusd), AMOUNT);

        vm.prank(wrapper);
        pusd.unwrap(address(usdce), alice, AMOUNT, address(0), "");

        assertEq(usdce.balanceOf(alice), AMOUNT);
        assertEq(usdce.balanceOf(vault), 0);
        assertEq(pusd.totalSupply(), 0);
    }
}
