// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Script} from "forge-std/Script.sol";
import {PoidhMarketplace} from "../src/PoidhMarketplace.sol";
import {Collections} from "./Collections.sol";

contract Deploy is Script {
    function run() external returns (PoidhMarketplace market) {
        address[] memory c = Collections.forChain(block.chainid);
        vm.startBroadcast();
        market = new PoidhMarketplace(c);
        vm.stopBroadcast();
    }
}
