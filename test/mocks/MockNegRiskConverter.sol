// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.34;

import { MockConditionalTokens } from "./MockConditionalTokens.sol";

/// @dev NOT the real NegRiskAdapter. One event, 3 candidates, no fee.
///      convertPositions only handles "NO of candidate 1 (indexSet = 1) -> YES of candidates 2 and 3".
contract MockNegRiskConverter {
    MockConditionalTokens public immutable ctf;
    address public immutable wcol = address(0xC01);

    constructor(MockConditionalTokens _ctf) {
        ctf = _ctf;
    }

    function getQuestionCount(bytes32) external pure returns (uint256) {
        return 3;
    }

    function getFeeBips(bytes32) external pure returns (uint256) {
        return 0;
    }

    function getPositionId(bytes32 questionId, bool outcome) public pure returns (uint256) {
        return uint256(keccak256(abi.encode(questionId, outcome)));
    }

    function convertPositions(bytes32 marketId, uint256 indexSet, uint256 amount) external {
        require(indexSet == 1, "mock: only candidate 1");

        // take NO of candidate 1 (question index 0)
        ctf.safeTransferFrom(msg.sender, address(this), getPositionId(marketId, false), amount, "");

        // give YES of candidates 2 and 3 (question index 1 and 2)
        ctf.mint(msg.sender, getPositionId(bytes32(uint256(marketId) | 1), true), amount);
        ctf.mint(msg.sender, getPositionId(bytes32(uint256(marketId) | 2), true), amount);
    }

    function onERC1155Received(address, address, uint256, uint256, bytes calldata) external pure returns (bytes4) {
        return this.onERC1155Received.selector;
    }
}

// convert only ("No 1" → "Yes 2" + "Yes 3")