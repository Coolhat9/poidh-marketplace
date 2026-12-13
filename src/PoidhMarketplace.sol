// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

interface IERC721 {
    function ownerOf(uint256 tokenId) external view returns (address);
    function transferFrom(address from, address to, uint256 tokenId) external;
    function safeTransferFrom(address from, address to, uint256 tokenId) external;
}

/// @title Fixed-price escrow marketplace for an immutable set of ERC721 collections
/// @notice No owner, no admin, no fee, no upgrade path. All ETH is pulled, never pushed during a sale.
/// @dev Send NFTs only through `list`. A plain `transferFrom` to this contract cannot be recovered.
contract PoidhMarketplace {
    struct Listing {
        address seller;
        uint96 price;
        address collection;
        uint256 tokenId;
    }

    mapping(address => bool) public isSupported;
    mapping(uint256 => Listing) public listings;
    mapping(address => uint256) public proceeds;
    /// @notice Active listing id for a token, 0 if none.
    mapping(address => mapping(uint256 => uint256)) public listingOf;

    /// @notice Upper bound on the royalty taken from a sale, in basis points.
    uint256 public constant MAX_ROYALTY_BPS = 1000;

    uint256 public nextListingId = 1;
    uint256[] private _activeIds;
    mapping(uint256 => uint256) private _activeIndex;
    uint256 private _lock = 1;

    event Listed(uint256 indexed listingId, address indexed seller, address indexed collection, uint256 tokenId, uint256 price);
    event Cancelled(uint256 indexed listingId);
    event Sold(uint256 indexed listingId, address indexed buyer, uint256 price, address royaltyReceiver, uint256 royalty);
    event Withdrawn(address indexed account, address indexed recipient, uint256 amount);

    error Unsupported();
    error BadPrice();
    error NotActive();
    error NotSeller();
    error WrongValue();
    error NothingToWithdraw();
    error TransferFailed();
    error Reentrancy();
    error EscrowFailed();

    modifier nonReentrant() {
        if (_lock != 1) revert Reentrancy();
        _lock = 2;
        _;
        _lock = 1;
    }

    constructor(address[] memory collections) {
        for (uint256 i; i < collections.length; ++i) {
            if (collections[i].code.length == 0) revert Unsupported();
            isSupported[collections[i]] = true;
        }
    }

    /// @notice Escrow an NFT you own. Approve this contract first.
    function list(address collection, uint256 tokenId, uint256 price) external nonReentrant returns (uint256 id) {
        if (!isSupported[collection]) revert Unsupported();
        if (price == 0 || price > type(uint96).max) revert BadPrice();

        // At most one active listing per token. The transfer below proves the caller owns it now.
        uint256 stale = listingOf[collection][tokenId];
        if (stale != 0) {
            _remove(stale);
            emit Cancelled(stale);
        }

        id = nextListingId++;
        listingOf[collection][tokenId] = id;
        listings[id] = Listing(msg.sender, uint96(price), collection, tokenId);
        _activeIndex[id] = _activeIds.length;
        _activeIds.push(id);

        IERC721(collection).transferFrom(msg.sender, address(this), tokenId);
        if (IERC721(collection).ownerOf(tokenId) != address(this)) revert EscrowFailed();

        emit Listed(id, msg.sender, collection, tokenId, price);
    }

    function cancel(uint256 id) external nonReentrant {
        Listing memory l = listings[id];
        if (l.seller == address(0)) revert NotActive();
        if (l.seller != msg.sender) revert NotSeller();
        _remove(id);
        // transferFrom, so a seller contract without a receiver hook can still recover its NFT
        IERC721(l.collection).transferFrom(address(this), msg.sender, l.tokenId);
        emit Cancelled(id);
    }

    function buy(uint256 id) external payable nonReentrant {
        Listing memory l = listings[id];
        if (l.seller == address(0)) revert NotActive();
        if (msg.value != l.price) revert WrongValue();
        _remove(id);

        (address receiver, uint256 royalty) = _royalty(l.collection, l.tokenId, msg.value);
        if (royalty != 0) proceeds[receiver] += royalty;
        proceeds[l.seller] += msg.value - royalty;

        IERC721(l.collection).safeTransferFrom(address(this), msg.sender, l.tokenId);
        emit Sold(id, msg.sender, msg.value, receiver, royalty);
    }

    function withdraw() external nonReentrant {
        _withdraw(msg.sender, msg.sender);
    }

    /// @notice Send your own proceeds to another address.
    function withdrawTo(address recipient) external nonReentrant {
        if (recipient == address(0)) revert TransferFailed();
        _withdraw(msg.sender, recipient);
    }

    /// @notice Anyone may trigger a payout, but funds only ever go to `account` itself.
    ///         Useful for royalty receivers that are contracts with no way to call `withdraw`.
    function withdrawFor(address account) external nonReentrant {
        _withdraw(account, account);
    }

    function activeCount() external view returns (uint256) {
        return _activeIds.length;
    }

    /// @notice Page through active listings, so frontends need no indexer. Order is not stable.
    function getActiveListings(uint256 offset, uint256 limit)
        external
        view
        returns (uint256[] memory ids, Listing[] memory items)
    {
        uint256 n = _activeIds.length;
        uint256 size = offset < n ? n - offset : 0;
        if (size > limit) size = limit;
        ids = new uint256[](size);
        items = new Listing[](size);
        for (uint256 i; i < size; ++i) {
            ids[i] = _activeIds[offset + i];
            items[i] = listings[ids[i]];
        }
    }

    function _remove(uint256 id) private {
        uint256 index = _activeIndex[id];
        uint256 last = _activeIds[_activeIds.length - 1];
        _activeIds[index] = last;
        _activeIndex[last] = index;
        _activeIds.pop();
        delete _activeIndex[id];
        delete listingOf[listings[id].collection][listings[id].tokenId];
        delete listings[id];
    }

    /// @dev ERC2981 if the collection answers sensibly, otherwise no royalty. Never blocks a sale by itself.
    function _royalty(address collection, uint256 tokenId, uint256 price) private view returns (address, uint256) {
        (bool ok, bytes memory data) =
            collection.staticcall{gas: 100_000}(abi.encodeWithSignature("royaltyInfo(uint256,uint256)", tokenId, price));
        if (!ok || data.length < 64) return (address(0), 0);
        (uint256 rawReceiver, uint256 amount) = abi.decode(data, (uint256, uint256));
        if (rawReceiver == 0 || rawReceiver > type(uint160).max) return (address(0), 0);
        uint256 cap = price * MAX_ROYALTY_BPS / 10_000;
        if (amount > cap) amount = cap;
        return (address(uint160(rawReceiver)), amount);
    }

    function _withdraw(address account, address recipient) private {
        uint256 amount = proceeds[account];
        if (amount == 0) revert NothingToWithdraw();
        proceeds[account] = 0;
        (bool ok,) = recipient.call{value: amount}("");
        if (!ok) revert TransferFailed();
        emit Withdrawn(account, recipient, amount);
    }
}
