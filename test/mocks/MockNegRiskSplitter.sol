// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.34;

import { CTFHelpers } from "@ctf-exchange-v2/src/adapters/libraries/CTFHelpers.sol";

import { MockERC20 } from "./MockERC20.sol";
import { MockConditionalTokens } from "./MockConditionalTokens.sol";

/// @dev NOT the real NegRiskAdapter. Only split, merge and redeem; redeem treats YES as the winner.
contract MockNegRiskSplitter {
    MockConditionalTokens public immutable ctf;
    MockERC20 public immutable usdce;
    address public immutable wcol = address(0xC01);

    /// @dev Result per market. Default (false) means YES wins. Set by the test, no "one winner" check.
    mapping(bytes32 => bool) public noWins;

    function setNoWins(bytes32 conditionId) external {
        noWins[conditionId] = true;
    }

    constructor(MockConditionalTokens _ctf, MockERC20 _usdce) {
        ctf = _ctf;
        usdce = _usdce;
    }

    function splitPosition(bytes32 conditionId, uint256 amount) external {
        uint256[] memory ids = CTFHelpers.positionIds(wcol, conditionId);
        usdce.transferFrom(msg.sender, address(this), amount);
        ctf.mint(msg.sender, ids[0], amount);
        ctf.mint(msg.sender, ids[1], amount);
    }

    function mergePositions(bytes32 conditionId, uint256 amount) external {
        uint256[] memory ids = CTFHelpers.positionIds(wcol, conditionId);
        ctf.burn(msg.sender, ids[0], amount);
        ctf.burn(msg.sender, ids[1], amount);
        usdce.transfer(msg.sender, amount);
    }

    function redeemPositions(bytes32 conditionId, uint256[] calldata amounts) external {
        uint256[] memory ids = CTFHelpers.positionIds(wcol, conditionId);
        ctf.burn(msg.sender, ids[0], amounts[0]);
        ctf.burn(msg.sender, ids[1], amounts[1]);
        usdce.transfer(msg.sender, noWins[conditionId] ? amounts[1] : amounts[0]);
    }
}

// split, merge, redeem (money ↔ Yes/No)