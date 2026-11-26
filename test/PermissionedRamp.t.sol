// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.34;

import { Test } from "@forge-std/src/Test.sol";
import { LibClone } from "@solady/src/utils/LibClone.sol";

import { PermissionedRamp } from "@ctf-exchange-v2/src/collateral/PermissionedRamp.sol";
import { CollateralToken } from "@ctf-exchange-v2/src/collateral/CollateralToken.sol";
import { CollateralErrors } from "@ctf-exchange-v2/src/collateral/abstract/CollateralErrors.sol";

import { MockERC20 } from "./mocks/MockERC20.sol";

contract PermissionedRampTest is Test {
    uint256 internal constant AMOUNT = 100e6;

    string internal constant WRAP = "Wrap";
    string internal constant UNWRAP = "Unwrap";

    MockERC20 internal usdc;
    MockERC20 internal usdce;
    CollateralToken internal pusd;
    PermissionedRamp internal ramp;

    address internal owner = makeAddr("owner");
    address internal admin = makeAddr("admin");
    address internal vault = makeAddr("vault");
    address internal alice = makeAddr("alice");

    address internal witness;
    uint256 internal witnessKey;
    uint256 internal deadline;

    function setUp() public {
        usdc = new MockERC20();
        usdce = new MockERC20();

        address implementation = address(new CollateralToken(address(usdc), address(usdce), vault));
        pusd = CollateralToken(LibClone.deployERC1967(implementation));
        pusd.initialize(owner);

        ramp = new PermissionedRamp(owner, admin, address(pusd));

        vm.prank(owner);
        pusd.addWrapper(address(ramp)); // ramp must be a wrapper

        (witness, witnessKey) = makeAddrAndKey("witness");
        vm.prank(admin);
        ramp.addWitness(witness);

        vm.prank(vault);
        usdc.approve(address(pusd), type(uint256).max); // needed for unwrap

        usdc.mint(alice, AMOUNT);
        vm.startPrank(alice);
        usdc.approve(address(ramp), AMOUNT);
        pusd.approve(address(ramp), AMOUNT);
        vm.stopPrank();

        deadline = block.timestamp + 1 hours;
    }

    function test_wrap() public {
        // 1. build the message the witness approves
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256("Wrap(address sender,address asset,address to,uint256 amount,uint256 nonce,uint256 deadline)"),
                alice, // sender
                address(usdc),
                alice, // to
                AMOUNT,
                0, // nonce
                deadline
            )
        );
        bytes32 domainSeparator = keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256("PermissionedRamp"),
                keccak256("1"),
                block.chainid,
                address(ramp)
            )
        );
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", domainSeparator, structHash));

        // 2. witness signs it
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(witnessKey, digest);

        // 3. alice wraps with the signature
        vm.prank(alice);
        ramp.wrap(address(usdc), alice, AMOUNT, 0, deadline, abi.encodePacked(r, s, v));

        assertEq(usdc.balanceOf(vault), AMOUNT);
        assertEq(pusd.balanceOf(alice), AMOUNT);
        assertEq(ramp.nonces(alice), 1);
    }

    function test_unwrap() public {
        // setup: alice has pUSD, vault has USDC
        vm.prank(owner);
        pusd.addMinter(owner);
        vm.prank(owner);
        pusd.mint(alice, AMOUNT);
        usdc.mint(vault, AMOUNT);

        // 1. build the message the witness approves
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256(
                    "Unwrap(address sender,address asset,address to,uint256 amount,uint256 nonce,uint256 deadline)"
                ),
                alice, // sender
                address(usdc),
                alice, // to
                AMOUNT,
                0, // nonce
                deadline
            )
        );
        bytes32 domainSeparator = keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256("PermissionedRamp"),
                keccak256("1"),
                block.chainid,
                address(ramp)
            )
        );
        bytes32 digest = keccak256(abi.encodePacked("\x19\x01", domainSeparator, structHash));

        // 2. witness signs it
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(witnessKey, digest);

        // 3. alice unwraps with the signature
        vm.prank(alice);
        ramp.unwrap(address(usdc), alice, AMOUNT, 0, deadline, abi.encodePacked(r, s, v));

        assertEq(pusd.balanceOf(alice), 0);
        assertEq(usdc.balanceOf(vault), 0);
        assertEq(pusd.totalSupply(), 0);
        assertEq(ramp.nonces(alice), 1);
    }

    function test_addAdmin() public {
        vm.prank(admin);
        ramp.addAdmin(alice);

        vm.prank(alice); // new admin can pause
        ramp.pause(address(usdc));

        assertTrue(ramp.paused(address(usdc)));
    }

    function test_removeAdmin() public {
        vm.startPrank(admin);
        ramp.addAdmin(alice);
        ramp.removeAdmin(alice);
        vm.stopPrank();

        vm.prank(alice);
        vm.expectRevert(abi.encodeWithSignature("Unauthorized()"));
        ramp.pause(address(usdc));
    }

    function test_addWitness() public {
        uint256 witnessRole = 1 << 1; // _ROLE_1

        vm.prank(admin);
        ramp.addWitness(alice);

        assertTrue(ramp.hasAnyRole(alice, witnessRole));
    }

    function test_removeWitness() public {
        uint256 witnessRole = 1 << 1; // _ROLE_1

        vm.prank(admin);
        ramp.removeWitness(witness); // added in setUp

        assertFalse(ramp.hasAnyRole(witness, witnessRole));
    }
}
