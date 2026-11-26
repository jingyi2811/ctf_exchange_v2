// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.34;

import { Test } from "@forge-std/src/Test.sol";

import { CTHelpers } from "@ctf-exchange-v2/src/adapters/libraries/CTHelpers.sol";
import { CTFExchange } from "@ctf-exchange-v2/src/exchange/CTFExchange.sol";
import { IAuthEE } from "@ctf-exchange-v2/src/exchange/interfaces/IAuth.sol";
import { IPausableEE } from "@ctf-exchange-v2/src/exchange/interfaces/IPausable.sol";
import { ITradingEE } from "@ctf-exchange-v2/src/exchange/interfaces/ITrading.sol";
import { ISignaturesEE } from "@ctf-exchange-v2/src/exchange/interfaces/ISignatures.sol";
import { ExchangeInitParams, Order, Side, SignatureType } from "@ctf-exchange-v2/src/exchange/libraries/Structs.sol";

import { MockERC20 } from "./mocks/MockERC20.sol";
import { MockConditionalTokens } from "./mocks/MockConditionalTokens.sol";
import { MockFactory } from "./mocks/MockFactory.sol";

contract CTFExchangeTest is Test {
    bytes32 internal constant CONDITION_ID = keccak256("condition");

    MockERC20 internal usdc;
    MockConditionalTokens internal ctf;
    CTFExchange internal exchange;

    address internal admin = makeAddr("admin"); // also an operator
    address internal feeReceiver = makeAddr("feeReceiver");

    address internal buyer;
    uint256 internal buyerKey;
    address internal seller;
    uint256 internal sellerKey;

    uint256 internal yes;

    function setUp() public {
        (buyer, buyerKey) = makeAddrAndKey("buyer");
        (seller, sellerKey) = makeAddrAndKey("seller");

        usdc = new MockERC20();
        ctf = new MockConditionalTokens();
        address factory = address(new MockFactory());

        exchange = new CTFExchange(
            ExchangeInitParams({
                admin: admin,
                collateral: address(usdc),
                ctf: address(ctf),
                ctfCollateral: address(usdc),
                outcomeTokenFactory: address(ctf),
                proxyFactory: factory,
                safeFactory: factory,
                feeReceiver: feeReceiver
            })
        );

        yes = CTHelpers.getPositionId(address(usdc), CTHelpers.getCollectionId(bytes32(0), CONDITION_ID, 1));

        // buyer has 50 USDC, seller has 100 YES
        usdc.mint(buyer, 50e6);
        vm.prank(buyer);
        usdc.approve(address(exchange), type(uint256).max);

        ctf.mint(seller, yes, 100e6);
        vm.prank(seller);
        ctf.setApprovalForAll(address(exchange), true);
    }

    function test_matchOrders() public {
        // 1. buyer: pay 50 USDC for 100 YES
        Order memory buyOrder = Order({
            salt: 1,
            maker: buyer,
            signer: buyer,
            tokenId: yes,
            makerAmount: 50e6,
            takerAmount: 100e6,
            side: Side.BUY,
            signatureType: SignatureType.EOA,
            timestamp: block.timestamp,
            metadata: bytes32(0),
            builder: bytes32(0),
            signature: ""
        });
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(buyerKey, exchange.hashOrder(buyOrder));
        buyOrder.signature = abi.encodePacked(r, s, v);

        // 2. seller: sell 100 YES for 50 USDC
        Order memory sellOrder = Order({
            salt: 2,
            maker: seller,
            signer: seller,
            tokenId: yes,
            makerAmount: 100e6,
            takerAmount: 50e6,
            side: Side.SELL,
            signatureType: SignatureType.EOA,
            timestamp: block.timestamp,
            metadata: bytes32(0),
            builder: bytes32(0),
            signature: ""
        });
        (v, r, s) = vm.sign(sellerKey, exchange.hashOrder(sellOrder));
        sellOrder.signature = abi.encodePacked(r, s, v);

        // 3. operator matches them
        Order[] memory makerOrders = new Order[](1);
        makerOrders[0] = sellOrder;

        uint256[] memory fillAmounts = new uint256[](1);
        fillAmounts[0] = 100e6;
        uint256[] memory fees = new uint256[](1); // no fee

        vm.prank(admin);
        exchange.matchOrders(CONDITION_ID, buyOrder, makerOrders, 50e6, fillAmounts, 0, fees);

        // 4. tokens swapped
        assertEq(ctf.balanceOf(buyer, yes), 100e6);
        assertEq(ctf.balanceOf(seller, yes), 0);
        assertEq(usdc.balanceOf(seller), 50e6);
        assertEq(usdc.balanceOf(buyer), 0);
    }

    function test_preapproveOrder_andInvalidate() public {
        // 1. buyer signs an order
        Order memory order = Order({
            salt: 1,
            maker: buyer,
            signer: buyer,
            tokenId: yes,
            makerAmount: 50e6,
            takerAmount: 100e6,
            side: Side.BUY,
            signatureType: SignatureType.EOA,
            timestamp: block.timestamp,
            metadata: bytes32(0),
            builder: bytes32(0),
            signature: ""
        });
        bytes32 orderHash = exchange.hashOrder(order);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(buyerKey, orderHash);
        order.signature = abi.encodePacked(r, s, v);

        // 2. operator preapproves it
        vm.prank(admin);
        exchange.preapproveOrder(order);

        // 3. now valid without a signature (reverts if not)
        order.signature = "";
        exchange.validateOrderSignature(orderHash, order);

        // 4. operator cancels the preapproval
        vm.prank(admin);
        exchange.invalidatePreapprovedOrder(orderHash);

        // 5. no signature is rejected again
        vm.expectRevert(ISignaturesEE.InvalidSignature.selector);
        exchange.validateOrderSignature(orderHash, order);
    }

    function test_pauseTrading() public {
        vm.prank(admin);
        exchange.pauseTrading();

        assertTrue(exchange.paused());
    }

    function test_unpauseTrading() public {
        vm.startPrank(admin);
        exchange.pauseTrading();
        exchange.unpauseTrading();
        vm.stopPrank();

        assertFalse(exchange.paused());
    }

    function test_setUserPauseBlockInterval() public {
        vm.prank(admin);
        exchange.setUserPauseBlockInterval(200);

        assertEq(exchange.userPauseBlockInterval(), 200);
    }

    function test_setFeeReceiver() public {
        address newReceiver = makeAddr("newReceiver");

        vm.prank(admin);
        exchange.setFeeReceiver(newReceiver);

        assertEq(exchange.getFeeReceiver(), newReceiver);
    }

    function test_setMaxFeeRate() public {
        vm.prank(admin);
        exchange.setMaxFeeRate(100); // 1%

        assertEq(exchange.getMaxFeeRate(), 100);
    }

    function test_adminFunctions_revertIfNotAdmin() public {
        vm.startPrank(buyer);

        vm.expectRevert(IAuthEE.NotAdmin.selector);
        exchange.pauseTrading();

        vm.expectRevert(IAuthEE.NotAdmin.selector);
        exchange.unpauseTrading();

        vm.expectRevert(IAuthEE.NotAdmin.selector);
        exchange.setUserPauseBlockInterval(200);

        vm.expectRevert(IAuthEE.NotAdmin.selector);
        exchange.setFeeReceiver(buyer);

        vm.expectRevert(IAuthEE.NotAdmin.selector);
        exchange.setMaxFeeRate(100);

        vm.stopPrank();
    }

    function test_threeCandidates_eachHasOwnMarket() public {
        // prices add up to 1.00: candidate 1 = 0.50, 2 = 0.30, 3 = 0.20
        uint256[3] memory costs = [uint256(50e6), 30e6, 20e6];
        usdc.mint(buyer, 50e6); // setUp already gave 50, total 100

        for (uint256 i = 0; i < 3; i++) {
            // each candidate has its own market and YES token
            bytes32 conditionId = keccak256(abi.encode("candidate", i + 1));
            uint256 yesToken =
                CTHelpers.getPositionId(address(usdc), CTHelpers.getCollectionId(bytes32(0), conditionId, 1));
            ctf.mint(seller, yesToken, 100e6);

            Order memory buyOrder = Order({
                salt: 1,
                maker: buyer,
                signer: buyer,
                tokenId: yesToken,
                makerAmount: costs[i],
                takerAmount: 100e6,
                side: Side.BUY,
                signatureType: SignatureType.EOA,
                timestamp: block.timestamp,
                metadata: bytes32(0),
                builder: bytes32(0),
                signature: ""
            });
            Order[] memory makerOrders = new Order[](1);
            makerOrders[0] = Order({
                salt: 2,
                maker: seller,
                signer: seller,
                tokenId: yesToken,
                makerAmount: 100e6,
                takerAmount: costs[i],
                side: Side.SELL,
                signatureType: SignatureType.EOA,
                timestamp: block.timestamp,
                metadata: bytes32(0),
                builder: bytes32(0),
                signature: ""
            });

            // sign both orders
            {
                (uint8 v, bytes32 r, bytes32 s) = vm.sign(buyerKey, exchange.hashOrder(buyOrder));
                buyOrder.signature = abi.encodePacked(r, s, v);
                (v, r, s) = vm.sign(sellerKey, exchange.hashOrder(makerOrders[0]));
                makerOrders[0].signature = abi.encodePacked(r, s, v);
            }

            uint256[] memory fillAmounts = new uint256[](1);
            fillAmounts[0] = 100e6;

            vm.prank(admin);
            exchange.matchOrders(conditionId, buyOrder, makerOrders, costs[i], fillAmounts, 0, new uint256[](1));

            assertEq(ctf.balanceOf(buyer, yesToken), 100e6);
        }

        assertEq(usdc.balanceOf(seller), 100e6);
        assertEq(usdc.balanceOf(buyer), 0);
    }

    function test_matchOrders_rejectsNegRiskToken() public {
        // same candidate 1 YES token that NegRiskCTFExchange.t.sol trades successfully
        bytes32 conditionId = keccak256(abi.encode("candidate", uint256(1)));
        uint256 negRiskYes = CTHelpers.getPositionId(
            makeAddr("wrappedCollateral"), CTHelpers.getCollectionId(bytes32(0), conditionId, 1)
        );

        // only tokenId matters: it's checked before signatures and balances
        Order memory order;
        order.tokenId = negRiskYes;
        Order[] memory makerOrders = new Order[](1);
        makerOrders[0] = order;

        vm.prank(admin);
        vm.expectRevert(ITradingEE.MismatchedTokenIds.selector);
        exchange.matchOrders(conditionId, order, makerOrders, 0, new uint256[](1), 0, new uint256[](1));
    }
}
