// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.34;

import { Test } from "@forge-std/src/Test.sol";
import { LibClone } from "@solady/src/utils/LibClone.sol";

import { CollateralOnramp } from "@ctf-exchange-v2/src/collateral/CollateralOnramp.sol";
import { CollateralToken } from "@ctf-exchange-v2/src/collateral/CollateralToken.sol";
import { CollateralErrors } from "@ctf-exchange-v2/src/collateral/abstract/CollateralErrors.sol";

import { MockERC20 } from "./mocks/MockERC20.sol";

contract CollateralOnrampTest is Test {
    uint256 internal constant AMOUNT = 100e6;

    MockERC20 internal usdc;
    MockERC20 internal usdce;
    CollateralToken internal pusd;
    CollateralOnramp internal onramp;

    address internal owner = makeAddr("owner");
    address internal admin = makeAddr("admin");
    address internal vault = makeAddr("vault");
    address internal alice = makeAddr("alice");

    function setUp() public {
        usdc = new MockERC20();
        usdce = new MockERC20();

        address implementation = address(new CollateralToken(address(usdc), address(usdce), vault));
        pusd = CollateralToken(LibClone.deployERC1967(implementation));
        pusd.initialize(owner);

        onramp = new CollateralOnramp(owner, admin, address(pusd));

        vm.prank(owner);
        pusd.addWrapper(address(onramp)); // onramp must be a wrapper
    }

    function test_wrap() public {
        usdc.mint(alice, AMOUNT);

        vm.startPrank(alice);
        usdc.approve(address(onramp), AMOUNT);
        onramp.wrap(address(usdc), alice, AMOUNT);
        vm.stopPrank();

        assertEq(usdc.balanceOf(alice), 0); // alice paid USDC
        assertEq(usdc.balanceOf(vault), AMOUNT); // vault holds it
        assertEq(pusd.balanceOf(alice), AMOUNT); // alice got pUSD
    }

    function test_addAdmin() public {
        vm.prank(admin);
        onramp.addAdmin(alice);

        vm.prank(alice); // new admin can pause
        onramp.pause(address(usdc));

        assertTrue(onramp.paused(address(usdc)));
    }

    function test_removeAdmin() public {
        vm.startPrank(admin);
        onramp.addAdmin(alice);
        onramp.removeAdmin(alice);
        vm.stopPrank();

        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSignature("Unauthorized()"));
        onramp.pause(address(usdc));
    }
}
