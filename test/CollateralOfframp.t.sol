// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.34;

import { Test } from "@forge-std/src/Test.sol";
import { Ownable } from "@solady/src/auth/Ownable.sol";
import { LibClone } from "@solady/src/utils/LibClone.sol";

import { CollateralOfframp } from "@ctf-exchange-v2/src/collateral/CollateralOfframp.sol";
import { CollateralToken } from "@ctf-exchange-v2/src/collateral/CollateralToken.sol";
import { CollateralErrors } from "@ctf-exchange-v2/src/collateral/abstract/CollateralErrors.sol";

import { MockERC20 } from "./mocks/MockERC20.sol";

contract CollateralOfframpTest is Test {
    uint256 internal constant AMOUNT = 100e6;

    MockERC20 internal usdc;
    MockERC20 internal usdce;
    CollateralToken internal pusd;
    CollateralOfframp internal offramp;

    address internal owner = makeAddr("owner");
    address internal admin = makeAddr("admin");
    address internal vault = makeAddr("vault");
    address internal minter = makeAddr("minter");
    address internal alice = makeAddr("alice");

    function setUp() public {
        usdc = new MockERC20();
        usdce = new MockERC20();

        address implementation = address(new CollateralToken(address(usdc), address(usdce), vault));
        pusd = CollateralToken(LibClone.deployERC1967(implementation));
        pusd.initialize(owner);

        offramp = new CollateralOfframp(owner, admin, address(pusd));

        vm.startPrank(owner);
        pusd.addWrapper(address(offramp)); // offramp must be a wrapper
        pusd.addMinter(minter);
        vm.stopPrank();

        // alice has pUSD, vault has USDC and lets pUSD pull it
        vm.prank(minter);
        pusd.mint(alice, AMOUNT);
        usdc.mint(vault, AMOUNT);
        vm.prank(vault);
        usdc.approve(address(pusd), AMOUNT);
    }

    function test_unwrap() public {
        vm.startPrank(alice);
        pusd.approve(address(offramp), AMOUNT);
        offramp.unwrap(address(usdc), alice, AMOUNT);
        vm.stopPrank();

        assertEq(pusd.balanceOf(alice), 0); // alice paid pUSD
        assertEq(usdc.balanceOf(alice), AMOUNT); // alice got USDC
        assertEq(usdc.balanceOf(vault), 0);
        assertEq(pusd.totalSupply(), 0); // pUSD burned
    }

    function test_addAdmin() public {
        vm.prank(admin);
        offramp.addAdmin(alice);

        vm.prank(alice); // new admin can pause
        offramp.pause(address(usdc));

        assertTrue(offramp.paused(address(usdc)));
    }

    function test_removeAdmin() public {
        vm.startPrank(admin);
        offramp.addAdmin(alice);
        offramp.removeAdmin(alice);
        vm.stopPrank();

        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSignature("Unauthorized()"));
        offramp.pause(address(usdc));
    }
}
