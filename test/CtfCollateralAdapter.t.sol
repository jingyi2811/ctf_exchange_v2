// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.34;

import { Test } from "@forge-std/src/Test.sol";
import { LibClone } from "@solady/src/utils/LibClone.sol";

import { CtfCollateralAdapter } from "@ctf-exchange-v2/src/adapters/CtfCollateralAdapter.sol";
import { CTFHelpers } from "@ctf-exchange-v2/src/adapters/libraries/CTFHelpers.sol";
import { CollateralToken } from "@ctf-exchange-v2/src/collateral/CollateralToken.sol";
import { CollateralErrors } from "@ctf-exchange-v2/src/collateral/abstract/CollateralErrors.sol";

import { MockERC20 } from "./mocks/MockERC20.sol";
import { MockConditionalTokens } from "./mocks/MockConditionalTokens.sol";

contract CtfCollateralAdapterTest is Test {
    uint256 internal constant AMOUNT = 100e6;
    bytes32 internal constant CONDITION_ID = keccak256("condition");

    MockERC20 internal usdce;
    MockConditionalTokens internal ctf;
    CollateralToken internal pusd;
    CtfCollateralAdapter internal adapter;

    address internal admin = makeAddr("admin");
    address internal vault = makeAddr("vault");
    address internal alice = makeAddr("alice");

    uint256 internal yes;
    uint256 internal no;

    function setUp() public {
        usdce = new MockERC20();
        ctf = new MockConditionalTokens();

        address implementation = address(new CollateralToken(address(new MockERC20()), address(usdce), vault));
        pusd = CollateralToken(LibClone.deployERC1967(implementation));
        pusd.initialize(admin);

        adapter = new CtfCollateralAdapter(admin, admin, address(ctf), address(pusd), address(usdce));

        uint256[] memory ids = CTFHelpers.positionIds(address(usdce), CONDITION_ID);
        yes = ids[0];
        no = ids[1];

        vm.startPrank(admin);
        pusd.addWrapper(address(adapter));
        pusd.addMinter(admin);
        pusd.mint(alice, AMOUNT); // alice has 100 pUSD
        vm.stopPrank();

        // vault holds the USDC.e behind that pUSD
        usdce.mint(vault, AMOUNT);
        vm.prank(vault);
        usdce.approve(address(pusd), type(uint256).max);

        vm.startPrank(alice);
        pusd.approve(address(adapter), type(uint256).max);
        ctf.setApprovalForAll(address(adapter), true);
        vm.stopPrank();
    }

    function test_mergePositions() public {
        // before
        assertEq(pusd.balanceOf(alice), AMOUNT);
        assertEq(ctf.balanceOf(alice, yes), 0);
        assertEq(ctf.balanceOf(alice, no), 0);

        vm.startPrank(alice);
        adapter.splitPosition(address(0), bytes32(0), CONDITION_ID, new uint256[](0), AMOUNT);

        // before (after the split)
        assertEq(pusd.balanceOf(alice), 0);
        assertEq(ctf.balanceOf(alice, yes), AMOUNT);
        assertEq(ctf.balanceOf(alice, no), AMOUNT);

        adapter.mergePositions(address(0), bytes32(0), CONDITION_ID, new uint256[](0), AMOUNT);
        vm.stopPrank();

        assertEq(pusd.balanceOf(alice), AMOUNT);
        assertEq(ctf.balanceOf(alice, yes), 0);
        assertEq(ctf.balanceOf(alice, no), 0);
    }

    function test_redeemPositions() public {
        // before
        assertEq(pusd.balanceOf(alice), AMOUNT);
        assertEq(ctf.balanceOf(alice, yes), 0);
        assertEq(ctf.balanceOf(alice, no), 0);

        vm.startPrank(alice);
        adapter.splitPosition(address(0), bytes32(0), CONDITION_ID, new uint256[](0), AMOUNT);

        // before (after the split)
        assertEq(pusd.balanceOf(alice), 0);
        assertEq(ctf.balanceOf(alice, yes), AMOUNT);
        assertEq(ctf.balanceOf(alice, no), AMOUNT);

        adapter.redeemPositions(address(0), bytes32(0), CONDITION_ID, new uint256[](0));
        vm.stopPrank();

        // the mock treats YES as the winner
        assertEq(pusd.balanceOf(alice), AMOUNT);
        assertEq(ctf.balanceOf(alice, yes), 0);
        assertEq(ctf.balanceOf(alice, no), 0);
    }

    function test_splitPosition_revertsWhenPaused() public {
        vm.prank(admin);
        adapter.pause(address(usdce));

        vm.prank(alice);
        vm.expectRevert(CollateralErrors.OnlyUnpaused.selector);
        adapter.splitPosition(address(0), bytes32(0), CONDITION_ID, new uint256[](0), AMOUNT);
    }

    function test_pause_revertsIfNotAdmin() public {
        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSignature("Unauthorized()"));
        adapter.pause(address(usdce));
    }
}
