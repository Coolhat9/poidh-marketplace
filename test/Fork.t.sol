// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test, console2} from "forge-std/Test.sol";
import {PoidhMarketplace, IERC721} from "../src/PoidhMarketplace.sol";
import {Collections} from "../script/Collections.sol";

interface IApprove {
    function approve(address to, uint256 tokenId) external;
}

/// Full list, cancel, relist, buy, withdraw cycle against each real collection.
contract ForkTest is Test {
    function test_ArbitrumV1() public { _run("ARBITRUM_RPC_URL", "https://arb1.arbitrum.io/rpc", Collections.ARB_V1); }
    function test_ArbitrumV2() public { _run("ARBITRUM_RPC_URL", "https://arb1.arbitrum.io/rpc", Collections.V2); }
    function test_ArbitrumV3() public { _run("ARBITRUM_RPC_URL", "https://arb1.arbitrum.io/rpc", Collections.V3); }
    function test_BaseV2() public { _run("BASE_RPC_URL", "https://base-rpc.publicnode.com", Collections.V2); }
    function test_BaseV3() public { _run("BASE_RPC_URL", "https://base-rpc.publicnode.com", Collections.V3); }
    function test_EthereumV3() public { _run("ETHEREUM_RPC_URL", "https://ethereum-rpc.publicnode.com", Collections.ETH_V3); }

    function _findToken(address nft) internal view returns (uint256, address) {
        for (uint256 id; id < 500; ++id) {
            try IERC721(nft).ownerOf(id) returns (address owner) {
                if (owner != address(0)) return (id, owner);
            } catch {}
        }
        revert("no token found");
    }

    function _run(string memory env, string memory fallbackUrl, address nft) internal {
        vm.createSelectFork(vm.envOr(env, fallbackUrl));
        PoidhMarketplace market = new PoidhMarketplace(Collections.forChain(block.chainid));
        (uint256 tokenId, address seller) = _findToken(nft);
        address buyer = makeAddr("poidh-market-fork-buyer-7f3a");
        vm.etch(buyer, "");

        vm.startPrank(seller);
        IApprove(nft).approve(address(market), tokenId);
        uint256 id = market.list(nft, tokenId, 1 ether);
        market.cancel(id);
        assertEq(IERC721(nft).ownerOf(tokenId), seller);
        IApprove(nft).approve(address(market), tokenId);
        id = market.list(nft, tokenId, 1 ether);
        vm.stopPrank();

        vm.deal(buyer, 1 ether);
        uint256 sellerBefore = seller.balance;
        uint256 marketBefore = address(market).balance; // the fork address may already hold ETH
        vm.prank(buyer);
        market.buy{value: 1 ether}(id);

        assertEq(IERC721(nft).ownerOf(tokenId), buyer);
        assertEq(seller.balance, sellerBefore, "nothing pushed on sale");
        assertEq(address(market).balance, marketBefore + 1 ether);
        uint256 owed = market.proceeds(seller);
        console2.log("seller proceeds", owed);
        assertGt(owed, 0);

        address payee = makeAddr("poidh-market-fork-payee-7f3a");
        vm.etch(payee, "");
        vm.prank(seller);
        market.withdrawTo(payee);
        assertEq(payee.balance, owed);
    }
}
