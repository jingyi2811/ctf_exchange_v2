// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.34;

import { Test } from "@forge-std/src/Test.sol";
import { Vm } from "@forge-std/src/Vm.sol";
import { LibClone } from "@solady/src/utils/LibClone.sol";

import { CTHelpers } from "@ctf-exchange-v2/src/adapters/libraries/CTHelpers.sol";
import { NegRiskCtfCollateralAdapter } from "@ctf-exchange-v2/src/adapters/NegRiskCtfCollateralAdapter.sol";
import { CollateralToken } from "@ctf-exchange-v2/src/collateral/CollateralToken.sol";
import { CTFExchange } from "@ctf-exchange-v2/src/exchange/CTFExchange.sol";
import { ITradingEE } from "@ctf-exchange-v2/src/exchange/interfaces/ITrading.sol";
import { ExchangeInitParams, Order, Side, SignatureType } from "@ctf-exchange-v2/src/exchange/libraries/Structs.sol";

import { MockERC20 } from "./mocks/MockERC20.sol";
import { MockConditionalTokens } from "./mocks/MockConditionalTokens.sol";
import { MockFactory } from "./mocks/MockFactory.sol";
import { MockNegRiskConverter } from "./mocks/MockNegRiskConverter.sol";

/// @dev Neg risk setup: same CTFExchange, but the outcome token factory is NegRiskCtfCollateralAdapter
contract NegRiskCTFExchangeTest is Test {
    MockConditionalTokens internal ctf;
    CollateralToken internal pusd;
    NegRiskCtfCollateralAdapter internal adapter;
    CTFExchange internal exchange;

    address internal admin = makeAddr("admin");
    address internal feeReceiver = makeAddr("feeReceiver");
    address internal vault = makeAddr("vault");
    address internal wrappedCollateral;

    function setUp() public {
        MockERC20 usdc = new MockERC20();
        MockERC20 usdce = new MockERC20();
        ctf = new MockConditionalTokens();
        address factory = address(new MockFactory());

        address implementation = address(new CollateralToken(address(usdc), address(usdce), vault));
        pusd = CollateralToken(LibClone.deployERC1967(implementation));
        pusd.initialize(admin);

        // real wrapper, on top of a mock of the underlying neg risk adapter
        MockNegRiskConverter mockNegRisk = new MockNegRiskConverter(ctf);
        wrappedCollateral = mockNegRisk.wcol();
        address negRiskAdapter = address(mockNegRisk);
        adapter = new NegRiskCtfCollateralAdapter(
            admin, admin, address(ctf), address(pusd), address(usdce), negRiskAdapter
        );
        vm.prank(admin);
        pusd.addWrapper(address(adapter));

        exchange = new CTFExchange(
            ExchangeInitParams({
                admin: admin,
                collateral: address(pusd),
                ctf: address(ctf),
                ctfCollateral: wrappedCollateral,
                outcomeTokenFactory: address(adapter),
                proxyFactory: factory,
                safeFactory: factory,
                feeReceiver: feeReceiver
            })
        );
    }

    function test_matchOrders_buyVsSell() public {
        (address buyer, uint256 buyerKey) = makeAddrAndKey("buyer");
        (address seller, uint256 sellerKey) = makeAddrAndKey("seller");

        // neg risk token IDs use the wrapped collateral
        bytes32 conditionId = keccak256("condition");
        uint256 yes = CTHelpers.getPositionId(wrappedCollateral, CTHelpers.getCollectionId(bytes32(0), conditionId, 1));

        // buyer has 50 pUSD, seller has 100 YES
        vm.startPrank(admin);
        pusd.addMinter(admin);
        pusd.mint(buyer, 50e6);
        vm.stopPrank();
        ctf.mint(seller, yes, 100e6);

        vm.prank(buyer);
        pusd.approve(address(exchange), 50e6);
        vm.prank(seller);
        ctf.setApprovalForAll(address(exchange), true);

        // buyer: pay 50 pUSD for 100 YES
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

        // seller: sell 100 YES for 50 pUSD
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

        Order[] memory makerOrders = new Order[](1);
        makerOrders[0] = sellOrder;
        uint256[] memory fillAmounts = new uint256[](1);
        fillAmounts[0] = 100e6;

        vm.prank(admin); // admin is also an operator
        exchange.matchOrders(conditionId, buyOrder, makerOrders, 50e6, fillAmounts, 0, new uint256[](1));

        assertEq(ctf.balanceOf(buyer, yes), 100e6);
        assertEq(ctf.balanceOf(seller, yes), 0);
        assertEq(pusd.balanceOf(seller), 50e6);
        assertEq(pusd.balanceOf(buyer), 0);
    }

    function test_threeCandidates_eachHasOwnMarket() public {
        Vm.Wallet memory buyer = vm.createWallet("buyer");
        Vm.Wallet memory seller = vm.createWallet("seller");

        // prices add up to 1.00: candidate 1 = 0.50, 2 = 0.30, 3 = 0.20
        uint256[3] memory costs = [uint256(50e6), 30e6, 20e6];

        vm.startPrank(admin);
        pusd.addMinter(admin);
        pusd.mint(buyer.addr, 100e6);
        vm.stopPrank();

        vm.prank(buyer.addr);
        pusd.approve(address(exchange), 100e6);
        vm.prank(seller.addr);
        ctf.setApprovalForAll(address(exchange), true);

        for (uint256 i = 0; i < 3; i++) {
            // each candidate has its own market and YES token
            bytes32 conditionId = keccak256(abi.encode("candidate", i + 1));
            uint256 yes =
                CTHelpers.getPositionId(wrappedCollateral, CTHelpers.getCollectionId(bytes32(0), conditionId, 1));
            ctf.mint(seller.addr, yes, 100e6);

            Order memory buyOrder = Order({
                salt: 1,
                maker: buyer.addr,
                signer: buyer.addr,
                tokenId: yes,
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
                maker: seller.addr,
                signer: seller.addr,
                tokenId: yes,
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
                (uint8 v, bytes32 r, bytes32 s) = vm.sign(buyer.privateKey, exchange.hashOrder(buyOrder));
                buyOrder.signature = abi.encodePacked(r, s, v);
                (v, r, s) = vm.sign(seller.privateKey, exchange.hashOrder(makerOrders[0]));
                makerOrders[0].signature = abi.encodePacked(r, s, v);
            }

            uint256[] memory fillAmounts = new uint256[](1);
            fillAmounts[0] = 100e6;

            vm.prank(admin);
            exchange.matchOrders(conditionId, buyOrder, makerOrders, costs[i], fillAmounts, 0, new uint256[](1));

            assertEq(ctf.balanceOf(buyer.addr, yes), 100e6);
        }

        assertEq(pusd.balanceOf(seller.addr), 100e6);
        assertEq(pusd.balanceOf(buyer.addr), 0);
    }

    /// @dev 3 candidates. Real NegRiskCtfCollateralAdapter, MOCK underlying adapter
    function test_convert_noOfCandidate1_toYesOfCandidates2And3() public {
        address alice = makeAddr("alice");

        MockNegRiskConverter negRisk = new MockNegRiskConverter(ctf);
        NegRiskCtfCollateralAdapter converter = new NegRiskCtfCollateralAdapter(
            admin, admin, address(ctf), address(pusd), address(new MockERC20()), address(negRisk)
        );

        // one event, each candidate is a question under the same marketId
        bytes32 marketId = bytes32(uint256(0xABC) << 8);
        uint256 no1 = negRisk.getPositionId(marketId, false);
        uint256 yes2 = negRisk.getPositionId(bytes32(uint256(marketId) | 1), true);
        uint256 yes3 = negRisk.getPositionId(bytes32(uint256(marketId) | 2), true);

        ctf.mint(alice, no1, 100e6);

        vm.startPrank(alice);
        ctf.setApprovalForAll(address(converter), true);
        converter.convertPositions(marketId, 1, 100e6); // indexSet 1 = candidate 1
        vm.stopPrank();

        assertEq(ctf.balanceOf(alice, no1), 0);
        assertEq(ctf.balanceOf(alice, yes2), 100e6);
        assertEq(ctf.balanceOf(alice, yes3), 100e6);
        // nothing left stuck in the adapter
        assertEq(ctf.balanceOf(address(converter), yes2), 0);
        assertEq(ctf.balanceOf(address(converter), yes3), 0);
    }
}
