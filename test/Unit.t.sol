// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {PoidhMarketplace} from "../src/PoidhMarketplace.sol";

contract MockNFT {
    mapping(uint256 => address) public ownerOf;
    mapping(address => mapping(address => bool)) public isApprovedForAll;
    address public royaltyReceiver;
    uint256 public royaltyBps;

    function mint(address to, uint256 id) external { ownerOf[id] = to; }
    function forceMove(address to, uint256 id) external { ownerOf[id] = to; }
    function setRoyalty(address r, uint256 bps) external { royaltyReceiver = r; royaltyBps = bps; }
    function setApprovalForAll(address op, bool ok) external { isApprovedForAll[msg.sender][op] = ok; }
    function royaltyInfo(uint256, uint256 price) external view returns (address, uint256) {
        return (royaltyReceiver, price * royaltyBps / 10_000);
    }
    function transferFrom(address from, address to, uint256 id) public {
        require(ownerOf[id] == from, "owner");
        require(msg.sender == from || isApprovedForAll[from][msg.sender], "auth");
        ownerOf[id] = to;
    }
    function safeTransferFrom(address from, address to, uint256 id) external {
        transferFrom(from, to, id);
        if (to.code.length != 0) {
            require(Receiver(to).onERC721Received(msg.sender, from, id, "") == Receiver.onERC721Received.selector);
        }
    }
}

interface Receiver {
    function onERC721Received(address, address, uint256, bytes calldata) external returns (bytes4);
}

/// Tries to re-enter `buy` from the receive hook.
contract ReentrantBuyer {
    PoidhMarketplace market;
    uint256 next;
    constructor(PoidhMarketplace m) { market = m; }
    function attack(uint256 first, uint256 second) external payable { next = second; market.buy{value: 1 ether}(first); }
    function onERC721Received(address, address, uint256, bytes calldata) external returns (bytes4) {
        market.buy{value: 1 ether}(next);
        return this.onERC721Received.selector;
    }
}

contract UnitTest is Test {
    PoidhMarketplace market;
    MockNFT nft;
    address seller = address(0x5E11E2);
    address buyer = address(0xB0FE2);
    address artist = address(0xA2715);

    function setUp() public {
        nft = new MockNFT();
        address[] memory c = new address[](1);
        c[0] = address(nft);
        market = new PoidhMarketplace(c);
        nft.mint(seller, 1);
        nft.mint(seller, 2);
        vm.prank(seller);
        nft.setApprovalForAll(address(market), true);
        vm.deal(buyer, 10 ether);
    }

    function _list(uint256 tokenId) internal returns (uint256) {
        vm.prank(seller);
        return market.list(address(nft), tokenId, 1 ether);
    }

    function test_SaleAccruesAndIsPulled() public {
        nft.setRoyalty(artist, 500);
        uint256 id = _list(1);
        assertEq(nft.ownerOf(1), address(market));

        vm.prank(buyer);
        market.buy{value: 1 ether}(id);

        assertEq(nft.ownerOf(1), buyer);
        assertEq(seller.balance, 0);
        assertEq(artist.balance, 0);
        assertEq(market.proceeds(seller), 0.95 ether);
        assertEq(market.proceeds(artist), 0.05 ether);
        assertEq(market.activeCount(), 0);

        vm.prank(seller);
        market.withdraw();
        market.withdrawFor(artist);
        assertEq(seller.balance, 0.95 ether);
        assertEq(artist.balance, 0.05 ether);
        assertEq(address(market).balance, 0);
    }

    function test_CancelReturnsNft() public {
        uint256 id = _list(1);
        vm.prank(seller);
        market.cancel(id);
        assertEq(nft.ownerOf(1), seller);
        vm.prank(buyer);
        vm.expectRevert(PoidhMarketplace.NotActive.selector);
        market.buy{value: 1 ether}(id);
    }

    function test_OnlySellerCancels() public {
        uint256 id = _list(1);
        vm.prank(buyer);
        vm.expectRevert(PoidhMarketplace.NotSeller.selector);
        market.cancel(id);
    }

    function test_OperatorCannotListAnothersToken() public {
        vm.prank(buyer);
        vm.expectRevert(bytes("owner"));
        market.list(address(nft), 1, 1 ether);
    }

    function test_WrongValueReverts() public {
        uint256 id = _list(1);
        vm.prank(buyer);
        vm.expectRevert(PoidhMarketplace.WrongValue.selector);
        market.buy{value: 2 ether}(id);
    }

    function test_RejectsUnsupportedAndZeroPrice() public {
        MockNFT other = new MockNFT();
        vm.expectRevert(PoidhMarketplace.Unsupported.selector);
        market.list(address(other), 1, 1 ether);
        vm.prank(seller);
        vm.expectRevert(PoidhMarketplace.BadPrice.selector);
        market.list(address(nft), 1, 0);
    }

    function test_ReentrancyBlocked() public {
        uint256 a = _list(1);
        uint256 b = _list(2);
        ReentrantBuyer attacker = new ReentrantBuyer(market);
        vm.expectRevert(PoidhMarketplace.Reentrancy.selector);
        attacker.attack{value: 2 ether}(a, b);
        assertEq(market.activeCount(), 2);
    }

    function test_PagingAfterRemoval() public {
        uint256 a = _list(1);
        uint256 b = _list(2);
        vm.prank(seller);
        market.cancel(a);
        (uint256[] memory ids,) = market.getActiveListings(0, 10);
        assertEq(ids.length, 1);
        assertEq(ids[0], b);
    }

    function test_RoyaltyIsCapped() public {
        nft.setRoyalty(artist, 10_000);
        uint256 id = _list(1);
        vm.prank(buyer);
        market.buy{value: 1 ether}(id);
        assertEq(market.proceeds(artist), 0.1 ether);
        assertEq(market.proceeds(seller), 0.9 ether);
    }

    function test_RelistingReplacesStaleListing() public {
        uint256 old = _list(1);
        nft.forceMove(buyer, 1);
        vm.startPrank(buyer);
        nft.setApprovalForAll(address(market), true);
        uint256 fresh = market.list(address(nft), 1, 2 ether);
        vm.stopPrank();
        assertEq(market.listingOf(address(nft), 1), fresh);
        assertEq(market.activeCount(), 1);
        vm.prank(seller);
        vm.expectRevert(PoidhMarketplace.NotActive.selector);
        market.cancel(old);
    }

    function testFuzz_NoEthLost(uint96 price, uint16 bps) public {
        vm.assume(price > 0);
        nft.setRoyalty(artist, bound(bps, 0, 10_000));
        vm.prank(seller);
        uint256 id = market.list(address(nft), 1, price);
        vm.deal(buyer, price);
        vm.prank(buyer);
        market.buy{value: price}(id);
        assertEq(market.proceeds(seller) + market.proceeds(artist), price);
    }
}
