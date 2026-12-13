// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

library Collections {
    address internal constant ARB_V1 = address(bytes20(hex"dffe8a4a4103f968ffd61fd082d08c41dcf9b940"));
    address internal constant V2 = address(bytes20(hex"ddfb1a53e7b73dba09f79fca24765c593d447a80"));
    address internal constant V3 = address(bytes20(hex"27e117cc9a8da363442e7bd0618939e3eeeacf6a"));
    address internal constant ETH_V3 = address(bytes20(hex"9c5f45d5e1382e4058d334d93c6c01442012a4d9"));

    function forChain(uint256 chainId) internal pure returns (address[] memory c) {
        if (chainId == 42161) {
            c = new address[](3);
            (c[0], c[1], c[2]) = (ARB_V1, V2, V3);
        } else if (chainId == 8453) {
            c = new address[](2);
            (c[0], c[1]) = (V2, V3);
        } else if (chainId == 1) {
            c = new address[](1);
            c[0] = ETH_V3;
        } else {
            revert("unsupported chain");
        }
    }
}
