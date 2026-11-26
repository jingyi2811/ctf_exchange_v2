// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.34;

import { ERC1155 } from "@solady/src/tokens/ERC1155.sol";

import { CTFHelpers } from "@ctf-exchange-v2/src/adapters/libraries/CTFHelpers.sol";

import { MockERC20 } from "./MockERC20.sol";

/// @dev Simplified ConditionalTokens. Binary markets only, and redeem always treats YES as the winner.
contract MockConditionalTokens is ERC1155 {
    function uri(uint256) public pure override returns (string memory) {
        return "";
    }

    // open mint/burn, for tests and the mock neg risk adapter
    function mint(address to, uint256 id, uint256 amount) external {
        _mint(to, id, amount, "");
    }

    function burn(address from, uint256 id, uint256 amount) external {
        _burn(from, id, amount);
    }

    function splitPosition(address collateral, bytes32, bytes32 conditionId, uint256[] calldata, uint256 amount)
        external
    {
        uint256[] memory ids = CTFHelpers.positionIds(collateral, conditionId);
        MockERC20(collateral).transferFrom(msg.sender, address(this), amount);
        _mint(msg.sender, ids[0], amount, "");
        _mint(msg.sender, ids[1], amount, "");
    }

    function mergePositions(address collateral, bytes32, bytes32 conditionId, uint256[] calldata, uint256 amount)
        external
    {
        uint256[] memory ids = CTFHelpers.positionIds(collateral, conditionId);
        _burn(msg.sender, ids[0], amount);
        _burn(msg.sender, ids[1], amount);
        MockERC20(collateral).transfer(msg.sender, amount);
    }

    function redeemPositions(address collateral, bytes32, bytes32 conditionId, uint256[] calldata) external {
        uint256[] memory ids = CTFHelpers.positionIds(collateral, conditionId);
        uint256 yes = balanceOf(msg.sender, ids[0]);
        _burn(msg.sender, ids[0], yes);
        _burn(msg.sender, ids[1], balanceOf(msg.sender, ids[1]));
        MockERC20(collateral).transfer(msg.sender, yes);
    }
}

//
//Conditional Tokens (CTF) is the contract that creates outcome tokens for a question.
//
//- Split: 1 collateral becomes 1 Yes + 1 No.
//- Merge: 1 Yes + 1 No becomes 1 collateral.
//- Redeem: after the result, winning tokens pay out; losing ones are worthless.