// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.34;

import { Test } from "@forge-std/src/Test.sol";
import { LibClone } from "@solady/src/utils/LibClone.sol";

import { NegRiskCtfCollateralAdapter } from "@ctf-exchange-v2/src/adapters/NegRiskCtfCollateralAdapter.sol";
import { CTFHelpers } from "@ctf-exchange-v2/src/adapters/libraries/CTFHelpers.sol";
import { CollateralToken } from "@ctf-exchange-v2/src/collateral/CollateralToken.sol";
import { CollateralErrors } from "@ctf-exchange-v2/src/collateral/abstract/CollateralErrors.sol";

import { MockERC20 } from "./mocks/MockERC20.sol";
import { MockNegRiskConverter } from "./mocks/MockNegRiskConverter.sol";
import { MockConditionalTokens } from "./mocks/MockConditionalTokens.sol";
import { MockNegRiskSplitter } from "./mocks/MockNegRiskSplitter.sol";

contract NegRiskCtfCollateralAdapterTest is Test {
    uint256 internal constant AMOUNT = 100e6;
    bytes32 internal constant CONDITION_ID = keccak256("condition");

    MockERC20 internal usdce;
    MockConditionalTokens internal ctf;
    CollateralToken internal pusd;
    NegRiskCtfCollateralAdapter internal adapter;
    MockNegRiskSplitter internal negRisk;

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

        negRisk = new MockNegRiskSplitter(ctf, usdce);
        adapter = new NegRiskCtfCollateralAdapter(
            admin, admin, address(ctf), address(pusd), address(usdce), address(negRisk)
        );

        uint256[] memory ids = CTFHelpers.positionIds(negRisk.wcol(), CONDITION_ID);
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

    /*------------------------- NEG RISK ONLY ---------------------------*/

    function test_splitPosition_goesThroughNegRiskAdapter() public {
        // token IDs a standard market would use
        uint256[] memory standardIds = CTFHelpers.positionIds(address(usdce), CONDITION_ID);

        // before
        assertEq(usdce.balanceOf(address(negRisk)), 0);
        assertEq(ctf.balanceOf(alice, yes), 0);

        vm.prank(alice);
        adapter.splitPosition(address(0), bytes32(0), CONDITION_ID, new uint256[](0), AMOUNT);

        // after: USDC.e went to the neg risk adapter, not the CTF
        assertEq(usdce.balanceOf(address(negRisk)), AMOUNT);
        assertEq(usdce.balanceOf(address(ctf)), 0);
        // tokens use wrapped collateral IDs, not USDC.e IDs
        assertEq(ctf.balanceOf(alice, yes), AMOUNT);
        assertEq(ctf.balanceOf(alice, no), AMOUNT);
        assertEq(ctf.balanceOf(alice, standardIds[0]), 0);
        assertEq(ctf.balanceOf(alice, standardIds[1]), 0);
    }

    /// @dev 3 candidates. "NO on candidate 1" becomes "YES on candidates 2 and 3"
    function test_convertPositions() public {
        MockConditionalTokens tokens = new MockConditionalTokens();
        MockNegRiskConverter converter = new MockNegRiskConverter(tokens);
        NegRiskCtfCollateralAdapter convertAdapter = new NegRiskCtfCollateralAdapter(
            admin, admin, address(tokens), address(pusd), address(usdce), address(converter)
        );

        bytes32 marketId = bytes32(uint256(0xABC) << 8);
        uint256 no1 = converter.getPositionId(marketId, false);
        uint256 yes2 = converter.getPositionId(bytes32(uint256(marketId) | 1), true);
        uint256 yes3 = converter.getPositionId(bytes32(uint256(marketId) | 2), true);
        tokens.mint(alice, no1, AMOUNT);

        // before
        assertEq(tokens.balanceOf(alice, no1), AMOUNT);
        assertEq(tokens.balanceOf(alice, yes2), 0);
        assertEq(tokens.balanceOf(alice, yes3), 0);

        vm.startPrank(alice);
        tokens.setApprovalForAll(address(convertAdapter), true);
        convertAdapter.convertPositions(marketId, 1, AMOUNT); // indexSet 1 = candidate 1
        vm.stopPrank();

        // after
        assertEq(tokens.balanceOf(alice, no1), 0);
        assertEq(tokens.balanceOf(alice, yes2), AMOUNT);
        assertEq(tokens.balanceOf(alice, yes3), AMOUNT);
    }

    /// @dev Scenario: 3 candidates, CANDIDATE 2 WINS. Alice holds 100 YES on each.
    function test_redeem_candidate2Wins() public {
        bytes32 candidate1 = keccak256("candidate 1");
        bytes32 candidate2 = keccak256("candidate 2"); // winner
        bytes32 candidate3 = keccak256("candidate 3");

        uint256 yes1 = CTFHelpers.positionIds(negRisk.wcol(), candidate1)[0];
        uint256 yes2 = CTFHelpers.positionIds(negRisk.wcol(), candidate2)[0];
        uint256 yes3 = CTFHelpers.positionIds(negRisk.wcol(), candidate3)[0];
        ctf.mint(alice, yes1, AMOUNT);
        ctf.mint(alice, yes2, AMOUNT);
        ctf.mint(alice, yes3, AMOUNT);
        usdce.mint(address(negRisk), AMOUNT); // only one winner to pay

        // result: candidates 1 and 3 lose
        negRisk.setNoWins(candidate1);
        negRisk.setNoWins(candidate3);

        // before (alice already has 100 pUSD from setUp)
        assertEq(pusd.balanceOf(alice), AMOUNT);

        vm.startPrank(alice);
        adapter.redeemPositions(address(0), bytes32(0), candidate1, new uint256[](0));
        assertEq(pusd.balanceOf(alice), AMOUNT); // candidate 1 lost: nothing

        adapter.redeemPositions(address(0), bytes32(0), candidate2, new uint256[](0));
        assertEq(pusd.balanceOf(alice), AMOUNT * 2); // candidate 2 won: +100

        adapter.redeemPositions(address(0), bytes32(0), candidate3, new uint256[](0));
        assertEq(pusd.balanceOf(alice), AMOUNT * 2); // candidate 3 lost: nothing
        vm.stopPrank();

        // all YES tokens are gone
        assertEq(ctf.balanceOf(alice, yes1), 0);
        assertEq(ctf.balanceOf(alice, yes2), 0);
        assertEq(ctf.balanceOf(alice, yes3), 0);
    }
}
