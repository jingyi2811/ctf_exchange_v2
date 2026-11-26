// SPDX-License-Identifier: BUSL-1.1
pragma solidity 0.8.34;

/// @dev Only what the exchange constructor reads from the proxy and safe factories
contract MockFactory {
    function getImplementation() external view returns (address) {
        return address(this);
    }

    function masterCopy() external view returns (address) {
        return address(this);
    }
}
