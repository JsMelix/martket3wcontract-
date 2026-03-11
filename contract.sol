#!/bin/bash

# ╔══════════════════════════════════════════════════════╗
# ║           MARKET3W - Project Setup Script            ║
# ╚══════════════════════════════════════════════════════╝

echo "🛒 Creando proyecto Market3W..."

# Crear estructura de carpetas
mkdir -p market3w-contracts/{contracts/{interfaces,libraries},script,test}
cd market3w-contracts

# ═══════════════════════════════════════════════════════
# 1. LIBRARY - Market3WLib.sol
# ═══════════════════════════════════════════════════════

cat > contracts/libraries/Market3WLib.sol << 'SOLEOF'
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

library Market3WLib {
    // ═══════════════════════════════════════════════
    //                    ENUMS
    // ═══════════════════════════════════════════════

    enum ProductStatus {
        Active,
        Paused,
        SoldOut,
        Removed
    }

    enum OrderStatus {
        Created,
        Paid,
        Shipped,
        Delivered,
        Completed,
        Disputed,
        Refunded,
        Cancelled
    }

    enum DisputeStatus {
        Open,
        UnderReview,
        ResolvedForBuyer,
        ResolvedForSeller,
        Split
    }

    enum Category {
        Electronics,
        Clothing,
        DigitalGoods,
        Services,
        Art,
        Collectibles,
        HomeGarden,
        Sports,
        Books,
        Other
    }

    // ═══════════════════════════════════════════════
    //                   STRUCTS
    // ═══════════════════════════════════════════════

    struct SellerProfile {
        address wallet;
        string storeName;
        string storeDescription;
        string metadataURI;
        uint256 totalSales;
        uint256 totalRevenue;
        uint256 registeredAt;
        bool isVerified;
        bool isActive;
    }

    struct Product {
        uint256 id;
        address seller;
        string title;
        string description;
        string imageURI;
        string metadataURI;
        Category category;
        uint256 price;
        uint256 stock;
        uint256 totalSold;
        ProductStatus status;
        uint256 createdAt;
        uint256 updatedAt;
    }

    struct Order {
        uint256 id;
        uint256 productId;
        address buyer;
        address seller;
        uint256 quantity;
        uint256 totalPrice;
        uint256 platformFee;
        uint256 sellerAmount;
        OrderStatus status;
        string shippingInfo;
        string trackingInfo;
        uint256 createdAt;
        uint256 paidAt;
        uint256 shippedAt;
        uint256 deliveredAt;
        uint256 completedAt;
        uint256 autoCompleteAt;
    }

    struct Dispute {
        uint256 id;
        uint256 orderId;
        address initiator;
        string reason;
        string evidence;
        string resolution;
        DisputeStatus status;
        uint256 createdAt;
        uint256 resolvedAt;
    }

    struct Review {
        uint256 orderId;
        address reviewer;
        address reviewed;
        uint8 rating;
        string comment;
        string responseComment;
        uint256 createdAt;
        bool exists;
    }
}
SOLEOF

echo "✅ Market3WLib.sol creado"

# ═══════════════════════════════════════════════════════
# 2. INTERFACES
# ═══════════════════════════════════════════════════════

cat > contracts/interfaces/IMarket3W.sol << 'SOLEOF'
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "../libraries/Market3WLib.sol";

interface IMarket3W {
    event SellerRegistered(address indexed seller, string storeName);
    event SellerUpdated(address indexed seller);
    event SellerVerified(address indexed seller);

    event ProductListed(
        uint256 indexed productId,
        address indexed seller,
        string title,
        uint256 price
    );
    event ProductUpdated(uint256 indexed productId);
    event ProductStatusChanged(
        uint256 indexed productId,
        Market3WLib.ProductStatus status
    );

    event OrderCreated(
        uint256 indexed orderId,
        uint256 indexed productId,
        address indexed buyer,
        uint256 totalPrice
    );
    event OrderPaid(uint256 indexed orderId);
    event OrderShipped(uint256 indexed orderId, string trackingInfo);
    event OrderDelivered(uint256 indexed orderId);
    event OrderCompleted(uint256 indexed orderId);
    event OrderCancelled(uint256 indexed orderId);
    event OrderRefunded(uint256 indexed orderId);

    event DisputeOpened(uint256 indexed disputeId, uint256 indexed orderId);
    event DisputeResolved(
        uint256 indexed disputeId,
        Market3WLib.DisputeStatus resolution
    );

    event ReviewSubmitted(
        uint256 indexed orderId,
        address indexed reviewer,
        uint8 rating
    );

    event PlatformFeeUpdated(uint256 newFee);
    event FundsWithdrawn(address indexed to, uint256 amount);
}
SOLEOF

cat > contracts/interfaces/IMarket3WEscrow.sol << 'SOLEOF'
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

interface IMarket3WEscrow {
    event FundsDeposited(uint256 indexed orderId, uint256 amount);
    event FundsReleased(uint256 indexed orderId, address indexed to, uint256 amount);
    event FundsRefunded(uint256 indexed orderId, address indexed to, uint256 amount);
    event FundsSplit(
        uint256 indexed orderId,
        uint256 buyerAmount,
        uint256 sellerAmount
    );
}
SOLEOF

echo "✅ Interfaces creadas"

# ═══════════════════════════════════════════════════════
# 3. ESCROW CONTRACT
# ═══════════════════════════════════════════════════════

cat > contracts/Market3WEscrow.sol << 'SOLEOF'
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "./interfaces/IMarket3WEscrow.sol";

/**
 * @title Market3WEscrow
 * @notice Gestiona los fondos en custodia para las ordenes del marketplace
 * @dev Soporta pagos en ETH nativo y tokens ERC20
 */
contract Market3WEscrow is Ownable, ReentrancyGuard, IMarket3WEscrow {
    using SafeERC20 for IERC20;

    // ═══════════════════════════════════════════════
    //                   STATE
    // ═══════════════════════════════════════════════

    address public marketplace;

    struct EscrowDeposit {
        uint256 amount;
        address token;
        address buyer;
        address seller;
        bool released;
        bool refunded;
        uint256 depositedAt;
    }

    mapping(uint256 => EscrowDeposit) public deposits;
    mapping(address => uint256) public platformFees;

    // ═══════════════════════════════════════════════
    //                  MODIFIERS
    // ═══════════════════════════════════════════════

    modifier onlyMarketplace() {
        require(msg.sender == marketplace, "M3W_ESCROW: Only marketplace");
        _;
    }

    // ═══════════════════════════════════════════════
    //                CONSTRUCTOR
    // ═══════════════════════════════════════════════

    constructor(address _owner) Ownable(_owner) {}

    // ═══════════════════════════════════════════════
    //             ADMIN FUNCTIONS
    // ═══════════════════════════════════════════════

    function setMarketplace(address _marketplace) external onlyOwner {
        require(_marketplace != address(0), "M3W_ESCROW: Zero address");
        marketplace = _marketplace;
    }

    // ═══════════════════════════════════════════════
    //            ESCROW OPERATIONS
    // ═══════════════════════════════════════════════

    /**
     * @notice Deposita ETH nativo en escrow
     */
    function depositETH(
        uint256 _orderId,
        address _buyer,
        address _seller
    ) external payable onlyMarketplace nonReentrant {
        require(msg.value > 0, "M3W_ESCROW: Zero value");
        require(deposits[_orderId].amount == 0, "M3W_ESCROW: Already deposited");

        deposits[_orderId] = EscrowDeposit({
            amount: msg.value,
            token: address(0),
            buyer: _buyer,
            seller: _seller,
            released: false,
            refunded: false,
            depositedAt: block.timestamp
        });

        emit FundsDeposited(_orderId, msg.value);
    }

    /**
     * @notice Deposita tokens ERC20 en escrow
     */
    function depositToken(
        uint256 _orderId,
        address _token,
        uint256 _amount,
        address _buyer,
        address _seller
    ) external onlyMarketplace nonReentrant {
        require(_amount > 0, "M3W_ESCROW: Zero amount");
        require(deposits[_orderId].amount == 0, "M3W_ESCROW: Already deposited");

        IERC20(_token).safeTransferFrom(msg.sender, address(this), _amount);

        deposits[_orderId] = EscrowDeposit({
            amount: _amount,
            token: _token,
            buyer: _buyer,
            seller: _seller,
            released: false,
            refunded: false,
            depositedAt: block.timestamp
        });

        emit FundsDeposited(_orderId, _amount);
    }

    /**
     * @notice Libera fondos al vendedor (menos fee de plataforma)
     */
    function releaseFunds(
        uint256 _orderId,
        uint256 _sellerAmount,
        uint256 _feeAmount
    ) external onlyMarketplace nonReentrant {
        EscrowDeposit storage deposit = deposits[_orderId];
        require(deposit.amount > 0, "M3W_ESCROW: No deposit");
        require(!deposit.released && !deposit.refunded, "M3W_ESCROW: Already processed");
        require(
            _sellerAmount + _feeAmount == deposit.amount,
            "M3W_ESCROW: Amount mismatch"
        );

        deposit.released = true;
        platformFees[deposit.token] += _feeAmount;

        if (deposit.token == address(0)) {
            (bool success, ) = payable(deposit.seller).call{value: _sellerAmount}("");
            require(success, "M3W_ESCROW: ETH transfer failed");
        } else {
            IERC20(deposit.token).safeTransfer(deposit.seller, _sellerAmount);
        }

        emit FundsReleased(_orderId, deposit.seller, _sellerAmount);
    }

    /**
     * @notice Reembolsa fondos al comprador
     */
    function refundFunds(uint256 _orderId) external onlyMarketplace nonReentrant {
        EscrowDeposit storage deposit = deposits[_orderId];
        require(deposit.amount > 0, "M3W_ESCROW: No deposit");
        require(!deposit.released && !deposit.refunded, "M3W_ESCROW: Already processed");

        deposit.refunded = true;

        if (deposit.token == address(0)) {
            (bool success, ) = payable(deposit.buyer).call{value: deposit.amount}("");
            require(success, "M3W_ESCROW: ETH refund failed");
        } else {
            IERC20(deposit.token).safeTransfer(deposit.buyer, deposit.amount);
        }

        emit FundsRefunded(_orderId, deposit.buyer, deposit.amount);
    }

    /**
     * @notice Divide fondos entre comprador y vendedor (resolucion de disputa)
     */
    function splitFunds(
        uint256 _orderId,
        uint256 _buyerAmount,
        uint256 _sellerAmount,
        uint256 _feeAmount
    ) external onlyMarketplace nonReentrant {
        EscrowDeposit storage deposit = deposits[_orderId];
        require(deposit.amount > 0, "M3W_ESCROW: No deposit");
        require(!deposit.released && !deposit.refunded, "M3W_ESCROW: Already processed");
        require(
            _buyerAmount + _sellerAmount + _feeAmount == deposit.amount,
            "M3W_ESCROW: Amount mismatch"
        );

        deposit.released = true;
        platformFees[deposit.token] += _feeAmount;

        if (deposit.token == address(0)) {
            if (_buyerAmount > 0) {
                (bool s1, ) = payable(deposit.buyer).call{value: _buyerAmount}("");
                require(s1, "M3W_ESCROW: Buyer transfer failed");
            }
            if (_sellerAmount > 0) {
                (bool s2, ) = payable(deposit.seller).call{value: _sellerAmount}("");
                require(s2, "M3W_ESCROW: Seller transfer failed");
            }
        } else {
            if (_buyerAmount > 0) {
                IERC20(deposit.token).safeTransfer(deposit.buyer, _buyerAmount);
            }
            if (_sellerAmount > 0) {
                IERC20(deposit.token).safeTransfer(deposit.seller, _sellerAmount);
            }
        }

        emit FundsSplit(_orderId, _buyerAmount, _sellerAmount);
    }

    /**
     * @notice Retira fees acumulados de la plataforma
     */
    function withdrawPlatformFees(
        address _token,
        address _to
    ) external onlyOwner nonReentrant {
        uint256 amount = platformFees[_token];
        require(amount > 0, "M3W_ESCROW: No fees");

        platformFees[_token] = 0;

        if (_token == address(0)) {
            (bool success, ) = payable(_to).call{value: amount}("");
            require(success, "M3W_ESCROW: Withdraw failed");
        } else {
            IERC20(_token).safeTransfer(_to, amount);
        }
    }

    // ═══════════════════════════════════════════════
    //                   VIEWS
    // ═══════════════════════════════════════════════

    function getDeposit(uint256 _orderId) external view returns (EscrowDeposit memory) {
        return deposits[_orderId];
    }

    receive() external payable {}
}
SOLEOF

echo "✅ Market3WEscrow.sol creado"

# ═══════════════════════════════════════════════════════
# 4. REPUTATION CONTRACT
# ═══════════════════════════════════════════════════════

cat > contracts/Market3WReputation.sol << 'SOLEOF'
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/Ownable.sol";
import "./libraries/Market3WLib.sol";

/**
 * @title Market3WReputation
 * @notice Gestiona las reviews y reputacion de vendedores/compradores
 */
contract Market3WReputation is Ownable {

    // ═══════════════════════════════════════════════
    //                   STATE
    // ═══════════════════════════════════════════════

    address public marketplace;

    mapping(uint256 => Market3WLib.Review) public reviews;
    mapping(address => uint256[]) public userReviewIds;

    struct RatingStats {
        uint256 totalRatings;
        uint256 sumRatings;
        uint256 fiveStars;
        uint256 fourStars;
        uint256 threeStars;
        uint256 twoStars;
        uint256 oneStars;
    }

    mapping(address => RatingStats) public userStats;

    // ═══════════════════════════════════════════════
    //                   EVENTS
    // ═══════════════════════════════════════════════

    event ReviewCreated(
        uint256 indexed orderId,
        address indexed reviewer,
        address indexed reviewed,
        uint8 rating
    );
    event ReviewResponseAdded(uint256 indexed orderId, address indexed seller);

    // ═══════════════════════════════════════════════
    //                 MODIFIERS
    // ═══════════════════════════════════════════════

    modifier onlyMarketplace() {
        require(msg.sender == marketplace, "M3W_REP: Only marketplace");
        _;
    }

    // ═══════════════════════════════════════════════
    //               CONSTRUCTOR
    // ═══════════════════════════════════════════════

    constructor(address _owner) Ownable(_owner) {}

    function setMarketplace(address _marketplace) external onlyOwner {
        require(_marketplace != address(0), "M3W_REP: Zero address");
        marketplace = _marketplace;
    }

    // ═══════════════════════════════════════════════
    //              CORE FUNCTIONS
    // ═══════════════════════════════════════════════

    function submitReview(
        uint256 _orderId,
        address _reviewer,
        address _reviewed,
        uint8 _rating,
        string calldata _comment
    ) external onlyMarketplace {
        require(_rating >= 1 && _rating <= 5, "M3W_REP: Invalid rating");
        require(!reviews[_orderId].exists, "M3W_REP: Already reviewed");

        reviews[_orderId] = Market3WLib.Review({
            orderId: _orderId,
            reviewer: _reviewer,
            reviewed: _reviewed,
            rating: _rating,
            comment: _comment,
            responseComment: "",
            createdAt: block.timestamp,
            exists: true
        });

        userReviewIds[_reviewed].push(_orderId);

        RatingStats storage stats = userStats[_reviewed];
        stats.totalRatings++;
        stats.sumRatings += _rating;

        if (_rating == 5) stats.fiveStars++;
        else if (_rating == 4) stats.fourStars++;
        else if (_rating == 3) stats.threeStars++;
        else if (_rating == 2) stats.twoStars++;
        else stats.oneStars++;

        emit ReviewCreated(_orderId, _reviewer, _reviewed, _rating);
    }

    function addReviewResponse(
        uint256 _orderId,
        address _seller,
        string calldata _response
    ) external onlyMarketplace {
        Market3WLib.Review storage review = reviews[_orderId];
        require(review.exists, "M3W_REP: Review not found");
        require(review.reviewed == _seller, "M3W_REP: Not the reviewed");
        require(bytes(review.responseComment).length == 0, "M3W_REP: Already responded");

        review.responseComment = _response;
        emit ReviewResponseAdded(_orderId, _seller);
    }

    // ═══════════════════════════════════════════════
    //                   VIEWS
    // ═══════════════════════════════════════════════

    function getAverageRating(address _user) external view returns (uint256) {
        RatingStats memory stats = userStats[_user];
        if (stats.totalRatings == 0) return 0;
        return (stats.sumRatings * 100) / stats.totalRatings;
    }

    function getUserReviewCount(address _user) external view returns (uint256) {
        return userReviewIds[_user].length;
    }

    function getUserReviews(
        address _user,
        uint256 _offset,
        uint256 _limit
    ) external view returns (Market3WLib.Review[] memory) {
        uint256[] storage ids = userReviewIds[_user];
        uint256 total = ids.length;

        if (_offset >= total) {
            return new Market3WLib.Review[](0);
        }

        uint256 end = _offset + _limit;
        if (end > total) end = total;
        uint256 count = end - _offset;

        Market3WLib.Review[] memory result = new Market3WLib.Review[](count);
        for (uint256 i = 0; i < count; i++) {
            result[i] = reviews[ids[_offset + i]];
        }
        return result;
    }

    function getReview(uint256 _orderId)
        external
        view
        returns (Market3WLib.Review memory)
    {
        return reviews[_orderId];
    }

    function getStats(address _user) external view returns (RatingStats memory) {
        return userStats[_user];
    }
}
SOLEOF

echo "✅ Market3WReputation.sol creado"

# ═══════════════════════════════════════════════════════
# 5. MAIN CONTRACT - Market3W.sol
# ═══════════════════════════════════════════════════════

cat > contracts/Market3W.sol << 'SOLEOF'
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/access/AccessControl.sol";
import "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import "@openzeppelin/contracts/utils/Pausable.sol";
import "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import "./libraries/Market3WLib.sol";
import "./Market3WEscrow.sol";
import "./Market3WReputation.sol";
import "./interfaces/IMarket3W.sol";

/**
 * @title Market3W - Marketplace Descentralizado Web3
 * @author Market3W Team
 * @notice Marketplace P2P descentralizado con escrow y reputacion
 * @dev Utiliza sistema modular: Escrow + Reputation + Core
 */
contract Market3W is AccessControl, ReentrancyGuard, Pausable, IMarket3W {
    using SafeERC20 for IERC20;

    // ═══════════════════════════════════════════════
    //                    ROLES
    // ═══════════════════════════════════════════════

    bytes32 public constant ADMIN_ROLE = keccak256("ADMIN_ROLE");
    bytes32 public constant MODERATOR_ROLE = keccak256("MODERATOR_ROLE");
    bytes32 public constant DISPUTE_RESOLVER_ROLE = keccak256("DISPUTE_RESOLVER_ROLE");

    // ═══════════════════════════════════════════════
    //                  CONSTANTS
    // ═══════════════════════════════════════════════

    uint256 public constant MAX_PLATFORM_FEE = 1000;
    uint256 public constant BASIS_POINTS = 10000;
    uint256 public constant AUTO_COMPLETE_PERIOD = 14 days;
    uint256 public constant DISPUTE_WINDOW = 7 days;
    uint256 public constant MIN_PRICE = 0.0001 ether;

    // ═══════════════════════════════════════════════
    //                    STATE
    // ═══════════════════════════════════════════════

    Market3WEscrow public escrow;
    Market3WReputation public reputation;

    uint256 public platformFee = 250;
    uint256 public productCounter;
    uint256 public orderCounter;
    uint256 public disputeCounter;

    mapping(address => bool) public acceptedTokens;
    mapping(address => Market3WLib.SellerProfile) public sellers;
    mapping(address => bool) public isSeller;
    address[] public sellerList;

    mapping(uint256 => Market3WLib.Product) public products;
    mapping(address => uint256[]) public sellerProducts;

    mapping(uint256 => Market3WLib.Order) public orders;
    mapping(address => uint256[]) public buyerOrders;
    mapping(address => uint256[]) public sellerOrders;

    mapping(uint256 => Market3WLib.Dispute) public disputes;
    mapping(uint256 => uint256) public orderToDispute;

    mapping(address => bool) public blacklisted;
    mapping(address => mapping(uint256 => bool)) public favorites;
    mapping(address => uint256[]) public userFavorites;

    // ═══════════════════════════════════════════════
    //                 MODIFIERS
    // ═══════════════════════════════════════════════

    modifier notBlacklisted() {
        require(!blacklisted[msg.sender], "M3W: Blacklisted");
        _;
    }

    modifier onlyRegisteredSeller() {
        require(isSeller[msg.sender], "M3W: Not a seller");
        require(sellers[msg.sender].isActive, "M3W: Seller inactive");
        _;
    }

    modifier productExists(uint256 _productId) {
        require(_productId > 0 && _productId <= productCounter, "M3W: Invalid product");
        _;
    }

    modifier orderExists(uint256 _orderId) {
        require(_orderId > 0 && _orderId <= orderCounter, "M3W: Invalid order");
        _;
    }

    modifier onlyProductOwner(uint256 _productId) {
        require(products[_productId].seller == msg.sender, "M3W: Not product owner");
        _;
    }

    // ═══════════════════════════════════════════════
    //                CONSTRUCTOR
    // ═══════════════════════════════════════════════

    constructor(
        address _admin,
        address _escrow,
        address _reputation
    ) {
        require(_admin != address(0), "M3W: Zero admin");

        _grantRole(DEFAULT_ADMIN_ROLE, _admin);
        _grantRole(ADMIN_ROLE, _admin);
        _grantRole(MODERATOR_ROLE, _admin);
        _grantRole(DISPUTE_RESOLVER_ROLE, _admin);

        escrow = Market3WEscrow(payable(_escrow));
        reputation = Market3WReputation(_reputation);

        acceptedTokens[address(0)] = true;
    }

    // ═══════════════════════════════════════════════════════════════
    //              SELLER MANAGEMENT
    // ═══════════════════════════════════════════════════════════════

    function registerSeller(
        string calldata _storeName,
        string calldata _description,
        string calldata _metadataURI
    ) external notBlacklisted whenNotPaused {
        require(!isSeller[msg.sender], "M3W: Already registered");
        require(bytes(_storeName).length > 0, "M3W: Empty store name");
        require(bytes(_storeName).length <= 50, "M3W: Store name too long");

        sellers[msg.sender] = Market3WLib.SellerProfile({
            wallet: msg.sender,
            storeName: _storeName,
            storeDescription: _description,
            metadataURI: _metadataURI,
            totalSales: 0,
            totalRevenue: 0,
            registeredAt: block.timestamp,
            isVerified: false,
            isActive: true
        });

        isSeller[msg.sender] = true;
        sellerList.push(msg.sender);

        emit SellerRegistered(msg.sender, _storeName);
    }

    function updateSellerProfile(
        string calldata _storeName,
        string calldata _description,
        string calldata _metadataURI
    ) external onlyRegisteredSeller {
        require(bytes(_storeName).length > 0, "M3W: Empty store name");

        Market3WLib.SellerProfile storage seller = sellers[msg.sender];
        seller.storeName = _storeName;
        seller.storeDescription = _description;
        seller.metadataURI = _metadataURI;

        emit SellerUpdated(msg.sender);
    }

    function verifySeller(address _seller) external onlyRole(MODERATOR_ROLE) {
        require(isSeller[_seller], "M3W: Not a seller");
        sellers[_seller].isVerified = true;
        emit SellerVerified(_seller);
    }

    // ═══════════════════════════════════════════════════════════════
    //              PRODUCT MANAGEMENT
    // ═══════════════════════════════════════════════════════════════

    function listProduct(
        string calldata _title,
        string calldata _description,
        string calldata _imageURI,
        string calldata _metadataURI,
        Market3WLib.Category _category,
        uint256 _price,
        uint256 _stock
    )
        external
        onlyRegisteredSeller
        notBlacklisted
        whenNotPaused
        returns (uint256 productId)
    {
        require(bytes(_title).length > 0, "M3W: Empty title");
        require(bytes(_title).length <= 100, "M3W: Title too long");
        require(_price >= MIN_PRICE, "M3W: Price too low");
        require(_stock > 0, "M3W: Zero stock");

        productCounter++;
        productId = productCounter;

        products[productId] = Market3WLib.Product({
            id: productId,
            seller: msg.sender,
            title: _title,
            description: _description,
            imageURI: _imageURI,
            metadataURI: _metadataURI,
            category: _category,
            price: _price,
            stock: _stock,
            totalSold: 0,
            status: Market3WLib.ProductStatus.Active,
            createdAt: block.timestamp,
            updatedAt: block.timestamp
        });

        sellerProducts[msg.sender].push(productId);

        emit ProductListed(productId, msg.sender, _title, _price);
    }

    function updateProduct(
        uint256 _productId,
        string calldata _title,
        string calldata _description,
        string calldata _imageURI,
        string calldata _metadataURI,
        Market3WLib.Category _category,
        uint256 _price,
        uint256 _stock
    )
        external
        productExists(_productId)
        onlyProductOwner(_productId)
    {
        require(bytes(_title).length > 0, "M3W: Empty title");
        require(_price >= MIN_PRICE, "M3W: Price too low");

        Market3WLib.Product storage product = products[_productId];
        require(
            product.status != Market3WLib.ProductStatus.Removed,
            "M3W: Product removed"
        );

        product.title = _title;
        product.description = _description;
        product.imageURI = _imageURI;
        product.metadataURI = _metadataURI;
        product.category = _category;
        product.price = _price;
        product.stock = _stock;
        product.updatedAt = block.timestamp;

        if (_stock == 0) {
            product.status = Market3WLib.ProductStatus.SoldOut;
        } else if (product.status == Market3WLib.ProductStatus.SoldOut) {
            product.status = Market3WLib.ProductStatus.Active;
        }

        emit ProductUpdated(_productId);
    }

    function setProductStatus(
        uint256 _productId,
        Market3WLib.ProductStatus _status
    )
        external
        productExists(_productId)
        onlyProductOwner(_productId)
    {
        products[_productId].status = _status;
        products[_productId].updatedAt = block.timestamp;
        emit ProductStatusChanged(_productId, _status);
    }

    function removeProduct(
        uint256 _productId
    ) external productExists(_productId) onlyRole(MODERATOR_ROLE) {
        products[_productId].status = Market3WLib.ProductStatus.Removed;
        products[_productId].updatedAt = block.timestamp;
        emit ProductStatusChanged(_productId, Market3WLib.ProductStatus.Removed);
    }

    // ═══════════════════════════════════════════════════════════════
    //              ORDER MANAGEMENT (ETH)
    // ═══════════════════════════════════════════════════════════════

    function purchaseWithETH(
        uint256 _productId,
        uint256 _quantity,
        string calldata _shippingInfo
    )
        external
        payable
        productExists(_productId)
        notBlacklisted
        whenNotPaused
        nonReentrant
        returns (uint256 orderId)
    {
        Market3WLib.Product storage product = products[_productId];

        require(
            product.status == Market3WLib.ProductStatus.Active,
            "M3W: Product not active"
        );
        require(_quantity > 0 && _quantity <= product.stock, "M3W: Invalid quantity");
        require(product.seller != msg.sender, "M3W: Cannot buy own product");

        uint256 totalPrice = product.price * _quantity;
        require(msg.value == totalPrice, "M3W: Incorrect payment");

        uint256 fee = (totalPrice * platformFee) / BASIS_POINTS;
        uint256 sellerAmount = totalPrice - fee;

        orderCounter++;
        orderId = orderCounter;

        orders[orderId] = Market3WLib.Order({
            id: orderId,
            productId: _productId,
            buyer: msg.sender,
            seller: product.seller,
            quantity: _quantity,
            totalPrice: totalPrice,
            platformFee: fee,
            sellerAmount: sellerAmount,
            status: Market3WLib.OrderStatus.Paid,
            shippingInfo: _shippingInfo,
            trackingInfo: "",
            createdAt: block.timestamp,
            paidAt: block.timestamp,
            shippedAt: 0,
            deliveredAt: 0,
            completedAt: 0,
            autoCompleteAt: 0
        });

        product.stock -= _quantity;
        if (product.stock == 0) {
            product.status = Market3WLib.ProductStatus.SoldOut;
        }

        buyerOrders[msg.sender].push(orderId);
        sellerOrders[product.seller].push(orderId);

        escrow.depositETH{value: msg.value}(
            orderId,
            msg.sender,
            product.seller
        );

        emit OrderCreated(orderId, _productId, msg.sender, totalPrice);
        emit OrderPaid(orderId);
    }

    function purchaseWithToken(
        uint256 _productId,
        uint256 _quantity,
        string calldata _shippingInfo,
        address _token
    )
        external
        productExists(_productId)
        notBlacklisted
        whenNotPaused
        nonReentrant
        returns (uint256 orderId)
    {
        require(acceptedTokens[_token], "M3W: Token not accepted");

        Market3WLib.Product storage product = products[_productId];
        require(
            product.status == Market3WLib.ProductStatus.Active,
            "M3W: Product not active"
        );
        require(_quantity > 0 && _quantity <= product.stock, "M3W: Invalid quantity");
        require(product.seller != msg.sender, "M3W: Cannot buy own product");

        uint256 totalPrice = product.price * _quantity;
        uint256 fee = (totalPrice * platformFee) / BASIS_POINTS;
        uint256 sellerAmount = totalPrice - fee;

        orderCounter++;
        orderId = orderCounter;

        orders[orderId] = Market3WLib.Order({
            id: orderId,
            productId: _productId,
            buyer: msg.sender,
            seller: product.seller,
            quantity: _quantity,
            totalPrice: totalPrice,
            platformFee: fee,
            sellerAmount: sellerAmount,
            status: Market3WLib.OrderStatus.Paid,
            shippingInfo: _shippingInfo,
            trackingInfo: "",
            createdAt: block.timestamp,
            paidAt: block.timestamp,
            shippedAt: 0,
            deliveredAt: 0,
            completedAt: 0,
            autoCompleteAt: 0
        });

        product.stock -= _quantity;
        if (product.stock == 0) {
            product.status = Market3WLib.ProductStatus.SoldOut;
        }

        buyerOrders[msg.sender].push(orderId);
        sellerOrders[product.seller].push(orderId);

        IERC20(_token).safeTransferFrom(msg.sender, address(this), totalPrice);
        IERC20(_token).forceApprove(address(escrow), totalPrice);
        escrow.depositToken(orderId, _token, totalPrice, msg.sender, product.seller);

        emit OrderCreated(orderId, _productId, msg.sender, totalPrice);
        emit OrderPaid(orderId);
    }

    // ═══════════════════════════════════════════════════════════════
    //              ORDER LIFECYCLE
    // ═══════════════════════════════════════════════════════════════

    function markShipped(
        uint256 _orderId,
        string calldata _trackingInfo
    ) external orderExists(_orderId) {
        Market3WLib.Order storage order = orders[_orderId];
        require(order.seller == msg.sender, "M3W: Not the seller");
        require(order.status == Market3WLib.OrderStatus.Paid, "M3W: Invalid status");

        order.status = Market3WLib.OrderStatus.Shipped;
        order.trackingInfo = _trackingInfo;
        order.shippedAt = block.timestamp;
        order.autoCompleteAt = block.timestamp + AUTO_COMPLETE_PERIOD;

        emit OrderShipped(_orderId, _trackingInfo);
    }

    function confirmDelivery(
        uint256 _orderId
    ) external orderExists(_orderId) {
        Market3WLib.Order storage order = orders[_orderId];
        require(order.buyer == msg.sender, "M3W: Not the buyer");
        require(
            order.status == Market3WLib.OrderStatus.Shipped,
            "M3W: Not shipped"
        );

        order.status = Market3WLib.OrderStatus.Delivered;
        order.deliveredAt = block.timestamp;

        emit OrderDelivered(_orderId);
    }

    function completeOrder(
        uint256 _orderId
    ) external orderExists(_orderId) nonReentrant {
        Market3WLib.Order storage order = orders[_orderId];
        require(order.buyer == msg.sender, "M3W: Not the buyer");
        require(
            order.status == Market3WLib.OrderStatus.Delivered ||
            order.status == Market3WLib.OrderStatus.Shipped,
            "M3W: Invalid status"
        );

        _completeOrder(_orderId);
    }

    function autoCompleteOrder(
        uint256 _orderId
    ) external orderExists(_orderId) nonReentrant {
        Market3WLib.Order storage order = orders[_orderId];
        require(
            order.status == Market3WLib.OrderStatus.Shipped,
            "M3W: Not shipped"
        );
        require(
            block.timestamp >= order.autoCompleteAt,
            "M3W: Auto-complete period not reached"
        );
        require(orderToDispute[_orderId] == 0, "M3W: Has active dispute");

        _completeOrder(_orderId);
    }

    function _completeOrder(uint256 _orderId) internal {
        Market3WLib.Order storage order = orders[_orderId];

        order.status = Market3WLib.OrderStatus.Completed;
        order.completedAt = block.timestamp;

        sellers[order.seller].totalSales++;
        sellers[order.seller].totalRevenue += order.sellerAmount;
        products[order.productId].totalSold += order.quantity;

        escrow.releaseFunds(_orderId, order.sellerAmount, order.platformFee);

        emit OrderCompleted(_orderId);
    }

    function cancelOrder(
        uint256 _orderId
    ) external orderExists(_orderId) nonReentrant {
        Market3WLib.Order storage order = orders[_orderId];
        require(
            msg.sender == order.buyer || msg.sender == order.seller,
            "M3W: Not authorized"
        );
        require(
            order.status == Market3WLib.OrderStatus.Paid,
            "M3W: Cannot cancel"
        );

        order.status = Market3WLib.OrderStatus.Cancelled;

        products[order.productId].stock += order.quantity;
        if (products[order.productId].status == Market3WLib.ProductStatus.SoldOut) {
            products[order.productId].status = Market3WLib.ProductStatus.Active;
        }

        escrow.refundFunds(_orderId);

        emit OrderCancelled(_orderId);
    }

    // ═══════════════════════════════════════════════════════════════
    //              DISPUTE MANAGEMENT
    // ═══════════════════════════════════════════════════════════════

    function openDispute(
        uint256 _orderId,
        string calldata _reason,
        string calldata _evidence
    ) external orderExists(_orderId) notBlacklisted {
        Market3WLib.Order storage order = orders[_orderId];
        require(
            msg.sender == order.buyer || msg.sender == order.seller,
            "M3W: Not authorized"
        );
        require(
            order.status == Market3WLib.OrderStatus.Shipped ||
            order.status == Market3WLib.OrderStatus.Delivered,
            "M3W: Invalid status for dispute"
        );
        require(orderToDispute[_orderId] == 0, "M3W: Dispute already exists");

        disputeCounter++;
        uint256 disputeId = disputeCounter;

        disputes[disputeId] = Market3WLib.Dispute({
            id: disputeId,
            orderId: _orderId,
            initiator: msg.sender,
            reason: _reason,
            evidence: _evidence,
            resolution: "",
            status: Market3WLib.DisputeStatus.Open,
            createdAt: block.timestamp,
            resolvedAt: 0
        });

        orderToDispute[_orderId] = disputeId;
        order.status = Market3WLib.OrderStatus.Disputed;

        emit DisputeOpened(disputeId, _orderId);
    }

    function resolveDisputeForBuyer(
        uint256 _disputeId,
        string calldata _resolution
    ) external onlyRole(DISPUTE_RESOLVER_ROLE) nonReentrant {
        Market3WLib.Dispute storage dispute = disputes[_disputeId];
        require(
            dispute.status == Market3WLib.DisputeStatus.Open ||
            dispute.status == Market3WLib.DisputeStatus.UnderReview,
            "M3W: Invalid dispute status"
        );

        dispute.status = Market3WLib.DisputeStatus.ResolvedForBuyer;
        dispute.resolution = _resolution;
        dispute.resolvedAt = block.timestamp;

        Market3WLib.Order storage order = orders[dispute.orderId];
        order.status = Market3WLib.OrderStatus.Refunded;

        products[order.productId].stock += order.quantity;

        escrow.refundFunds(dispute.orderId);

        emit DisputeResolved(_disputeId, Market3WLib.DisputeStatus.ResolvedForBuyer);
        emit OrderRefunded(dispute.orderId);
    }

    function resolveDisputeForSeller(
        uint256 _disputeId,
        string calldata _resolution
    ) external onlyRole(DISPUTE_RESOLVER_ROLE) nonReentrant {
        Market3WLib.Dispute storage dispute = disputes[_disputeId];
        require(
            dispute.status == Market3WLib.DisputeStatus.Open ||
            dispute.status == Market3WLib.DisputeStatus.UnderReview,
            "M3W: Invalid dispute status"
        );

        dispute.status = Market3WLib.DisputeStatus.ResolvedForSeller;
        dispute.resolution = _resolution;
        dispute.resolvedAt = block.timestamp;

        _completeOrder(dispute.orderId);

        emit DisputeResolved(_disputeId, Market3WLib.DisputeStatus.ResolvedForSeller);
    }

    function resolveDisputeWithSplit(
        uint256 _disputeId,
        uint256 _buyerPercentage,
        string calldata _resolution
    ) external onlyRole(DISPUTE_RESOLVER_ROLE) nonReentrant {
        require(_buyerPercentage <= BASIS_POINTS, "M3W: Invalid percentage");

        Market3WLib.Dispute storage dispute = disputes[_disputeId];
        require(
            dispute.status == Market3WLib.DisputeStatus.Open ||
            dispute.status == Market3WLib.DisputeStatus.UnderReview,
            "M3W: Invalid dispute status"
        );

        dispute.status = Market3WLib.DisputeStatus.Split;
        dispute.resolution = _resolution;
        dispute.resolvedAt = block.timestamp;

        Market3WLib.Order storage order = orders[dispute.orderId];
        order.status = Market3WLib.OrderStatus.Completed;
        order.completedAt = block.timestamp;

        uint256 buyerAmount = (order.totalPrice * _buyerPercentage) / BASIS_POINTS;
        uint256 remaining = order.totalPrice - buyerAmount;
        uint256 fee = (remaining * platformFee) / BASIS_POINTS;
        uint256 sellerAmount = remaining - fee;

        escrow.splitFunds(dispute.orderId, buyerAmount, sellerAmount, fee);

        emit DisputeResolved(_disputeId, Market3WLib.DisputeStatus.Split);
    }

    // ═══════════════════════════════════════════════════════════════
    //              REVIEWS
    // ═══════════════════════════════════════════════════════════════

    function leaveReview(
        uint256 _orderId,
        uint8 _rating,
        string calldata _comment
    ) external orderExists(_orderId) {
        Market3WLib.Order memory order = orders[_orderId];
        require(order.buyer == msg.sender, "M3W: Not the buyer");
        require(
            order.status == Market3WLib.OrderStatus.Completed,
            "M3W: Order not completed"
        );

        reputation.submitReview(
            _orderId,
            msg.sender,
            order.seller,
            _rating,
            _comment
        );

        emit ReviewSubmitted(_orderId, msg.sender, _rating);
    }

    function respondToReview(
        uint256 _orderId,
        string calldata _response
    ) external orderExists(_orderId) {
        Market3WLib.Order memory order = orders[_orderId];
        require(order.seller == msg.sender, "M3W: Not the seller");

        reputation.addReviewResponse(_orderId, msg.sender, _response);
    }

    // ═══════════════════════════════════════════════════════════════
    //              FAVORITES
    // ═══════════════════════════════════════════════════════════════

    function toggleFavorite(uint256 _productId) external productExists(_productId) {
        if (favorites[msg.sender][_productId]) {
            favorites[msg.sender][_productId] = false;
        } else {
            favorites[msg.sender][_productId] = true;
            userFavorites[msg.sender].push(_productId);
        }
    }

    // ═══════════════════════════════════════════════════════════════
    //              ADMIN FUNCTIONS
    // ═══════════════════════════════════════════════════════════════

    function setPlatformFee(uint256 _fee) external onlyRole(ADMIN_ROLE) {
        require(_fee <= MAX_PLATFORM_FEE, "M3W: Fee too high");
        platformFee = _fee;
        emit PlatformFeeUpdated(_fee);
    }

    function addAcceptedToken(address _token) external onlyRole(ADMIN_ROLE) {
        require(_token != address(0), "M3W: Zero address");
        acceptedTokens[_token] = true;
    }

    function removeAcceptedToken(address _token) external onlyRole(ADMIN_ROLE) {
        acceptedTokens[_token] = false;
    }

    function blacklistUser(address _user) external onlyRole(MODERATOR_ROLE) {
        blacklisted[_user] = true;
        if (isSeller[_user]) {
            sellers[_user].isActive = false;
        }
    }

    function unblacklistUser(address _user) external onlyRole(MODERATOR_ROLE) {
        blacklisted[_user] = false;
    }

    function toggleSellerActive(
        address _seller,
        bool _active
    ) external onlyRole(MODERATOR_ROLE) {
        require(isSeller[_seller], "M3W: Not a seller");
        sellers[_seller].isActive = _active;
    }

    function pause() external onlyRole(ADMIN_ROLE) {
        _pause();
    }

    function unpause() external onlyRole(ADMIN_ROLE) {
        _unpause();
    }

    function withdrawPlatformFees(
        address _token,
        address _to
    ) external onlyRole(ADMIN_ROLE) {
        require(_to != address(0), "M3W: Zero address");
        escrow.withdrawPlatformFees(_token, _to);
        emit FundsWithdrawn(_to, 0);
    }

    // ═══════════════════════════════════════════════════════════════
    //              VIEW FUNCTIONS
    // ═══════════════════════════════════════════════════════════════

    function getProduct(
        uint256 _productId
    ) external view returns (Market3WLib.Product memory) {
        return products[_productId];
    }

    function getOrder(
        uint256 _orderId
    ) external view returns (Market3WLib.Order memory) {
        return orders[_orderId];
    }

    function getDispute(
        uint256 _disputeId
    ) external view returns (Market3WLib.Dispute memory) {
        return disputes[_disputeId];
    }

    function getSellerProfile(
        address _seller
    ) external view returns (Market3WLib.SellerProfile memory) {
        return sellers[_seller];
    }

    function getSellerProducts(
        address _seller
    ) external view returns (uint256[] memory) {
        return sellerProducts[_seller];
    }

    function getBuyerOrders(
        address _buyer
    ) external view returns (uint256[] memory) {
        return buyerOrders[_buyer];
    }

    function getSellerOrders(
        address _seller
    ) external view returns (uint256[] memory) {
        return sellerOrders[_seller];
    }

    function getProducts(
        uint256 _offset,
        uint256 _limit
    ) external view returns (Market3WLib.Product[] memory) {
        if (_offset >= productCounter) {
            return new Market3WLib.Product[](0);
        }

        uint256 end = _offset + _limit;
        if (end > productCounter) end = productCounter;
        uint256 count = end - _offset;

        Market3WLib.Product[] memory result = new Market3WLib.Product[](count);
        for (uint256 i = 0; i < count; i++) {
            result[i] = products[_offset + i + 1];
        }
        return result;
    }

    function getProductsByCategory(
        Market3WLib.Category _category,
        uint256 _offset,
        uint256 _limit
    ) external view returns (Market3WLib.Product[] memory) {
        uint256 count = 0;
        for (uint256 i = 1; i <= productCounter; i++) {
            if (
                products[i].category == _category &&
                products[i].status == Market3WLib.ProductStatus.Active
            ) {
                count++;
            }
        }

        if (_offset >= count || _limit == 0) {
            return new Market3WLib.Product[](0);
        }

        uint256 end = _offset + _limit;
        if (end > count) end = count;
        uint256 resultCount = end - _offset;

        Market3WLib.Product[] memory result = new Market3WLib.Product[](resultCount);
        uint256 found = 0;
        uint256 added = 0;

        for (uint256 i = 1; i <= productCounter && added < resultCount; i++) {
            if (
                products[i].category == _category &&
                products[i].status == Market3WLib.ProductStatus.Active
            ) {
                if (found >= _offset) {
                    result[added] = products[i];
                    added++;
                }
                found++;
            }
        }
        return result;
    }

    function getTotalSellers() external view returns (uint256) {
        return sellerList.length;
    }

    function getTotalProducts() external view returns (uint256) {
        return productCounter;
    }

    function getTotalOrders() external view returns (uint256) {
        return orderCounter;
    }

    function getSellerRating(address _seller) external view returns (uint256) {
        return reputation.getAverageRating(_seller);
    }

    // ═══════════════════════════════════════════════════════════════
    //              EMERGENCY
    // ═══════════════════════════════════════════════════════════════

    function emergencyTokenRecovery(
        address _token,
        address _to,
        uint256 _amount
    ) external onlyRole(DEFAULT_ADMIN_ROLE) {
        IERC20(_token).safeTransfer(_to, _amount);
    }

    receive() external payable {
        revert("M3W: Use purchase functions");
    }
}
SOLEOF

echo "✅ Market3W.sol creado"

# ═══════════════════════════════════════════════════════
# 6. DEPLOY SCRIPT
# ═══════════════════════════════════════════════════════

cat > script/DeployMarket3W.s.sol << 'SOLEOF'
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Script.sol";
import "../contracts/Market3W.sol";
import "../contracts/Market3WEscrow.sol";
import "../contracts/Market3WReputation.sol";

contract DeployMarket3W is Script {
    function run() external {
        uint256 deployerPrivateKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerPrivateKey);

        console.log("Deploying Market3W with deployer:", deployer);
        console.log("Deployer balance:", deployer.balance);

        vm.startBroadcast(deployerPrivateKey);

        // 1. Deploy Escrow
        Market3WEscrow escrow = new Market3WEscrow(deployer);
        console.log("Escrow deployed at:", address(escrow));

        // 2. Deploy Reputation
        Market3WReputation reputation = new Market3WReputation(deployer);
        console.log("Reputation deployed at:", address(reputation));

        // 3. Deploy Marketplace principal
        Market3W marketplace = new Market3W(
            deployer,
            address(escrow),
            address(reputation)
        );
        console.log("Market3W deployed at:", address(marketplace));

        // 4. Configurar permisos
        escrow.setMarketplace(address(marketplace));
        reputation.setMarketplace(address(marketplace));

        console.log("");
        console.log("========== DEPLOYMENT COMPLETE ==========");
        console.log("Admin:       ", deployer);
        console.log("Escrow:      ", address(escrow));
        console.log("Reputation:  ", address(reputation));
        console.log("Marketplace: ", address(marketplace));
        console.log("==========================================");

        vm.stopBroadcast();
    }
}
SOLEOF

echo "✅ DeployMarket3W.s.sol creado"

# ═══════════════════════════════════════════════════════
# 7. TEST FILE
# ═══════════════════════════════════════════════════════

cat > test/Market3W.t.sol << 'SOLEOF'
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../contracts/Market3W.sol";
import "../contracts/Market3WEscrow.sol";
import "../contracts/Market3WReputation.sol";
import "../contracts/libraries/Market3WLib.sol";

contract Market3WTest is Test {
    Market3W public marketplace;
    Market3WEscrow public escrow;
    Market3WReputation public reputation;

    address public admin = makeAddr("admin");
    address public seller1 = makeAddr("seller1");
    address public seller2 = makeAddr("seller2");
    address public buyer1 = makeAddr("buyer1");
    address public buyer2 = makeAddr("buyer2");
    address public moderator = makeAddr("moderator");

    uint256 constant PRODUCT_PRICE = 1 ether;

    function setUp() public {
        vm.startPrank(admin);

        escrow = new Market3WEscrow(admin);
        reputation = new Market3WReputation(admin);
        marketplace = new Market3W(admin, address(escrow), address(reputation));

        escrow.setMarketplace(address(marketplace));
        reputation.setMarketplace(address(marketplace));

        marketplace.grantRole(marketplace.MODERATOR_ROLE(), moderator);

        vm.stopPrank();

        vm.deal(buyer1, 100 ether);
        vm.deal(buyer2, 100 ether);
    }

    // ═══════════════════════════════════════════════
    //            SELLER REGISTRATION
    // ═══════════════════════════════════════════════

    function test_RegisterSeller() public {
        vm.prank(seller1);
        marketplace.registerSeller("TechStore", "Best tech products", "ipfs://meta1");

        assertTrue(marketplace.isSeller(seller1));
        Market3WLib.SellerProfile memory profile = marketplace.getSellerProfile(seller1);
        assertEq(profile.storeName, "TechStore");
        assertTrue(profile.isActive);
    }

    function test_RevertDoubleRegistration() public {
        vm.startPrank(seller1);
        marketplace.registerSeller("TechStore", "Best tech", "ipfs://meta1");

        vm.expectRevert("M3W: Already registered");
        marketplace.registerSeller("TechStore2", "desc", "ipfs://meta2");
        vm.stopPrank();
    }

    // ═══════════════════════════════════════════════
    //            PRODUCT LISTING
    // ═══════════════════════════════════════════════

    function test_ListProduct() public {
        _registerSeller(seller1);

        vm.prank(seller1);
        uint256 productId = marketplace.listProduct(
            "Laptop Gaming",
            "RTX 4090 laptop",
            "ipfs://img1",
            "ipfs://meta1",
            Market3WLib.Category.Electronics,
            PRODUCT_PRICE,
            10
        );

        assertEq(productId, 1);
        Market3WLib.Product memory product = marketplace.getProduct(1);
        assertEq(product.title, "Laptop Gaming");
        assertEq(product.price, PRODUCT_PRICE);
        assertEq(product.stock, 10);
        assertTrue(product.status == Market3WLib.ProductStatus.Active);
    }

    function test_UpdateProduct() public {
        _registerSeller(seller1);
        _listProduct(seller1);

        vm.prank(seller1);
        marketplace.updateProduct(
            1,
            "Updated Laptop",
            "New description",
            "ipfs://img2",
            "ipfs://meta2",
            Market3WLib.Category.Electronics,
            2 ether,
            5
        );

        Market3WLib.Product memory product = marketplace.getProduct(1);
        assertEq(product.title, "Updated Laptop");
        assertEq(product.price, 2 ether);
    }

    // ═══════════════════════════════════════════════
    //            PURCHASE FLOW
    // ═══════════════════════════════════════════════

    function test_PurchaseWithETH() public {
        _registerSeller(seller1);
        _listProduct(seller1);

        vm.prank(buyer1);
        uint256 orderId = marketplace.purchaseWithETH{value: PRODUCT_PRICE}(
            1, 1, "encrypted_shipping_info"
        );

        assertEq(orderId, 1);
        Market3WLib.Order memory order = marketplace.getOrder(1);
        assertEq(order.buyer, buyer1);
        assertEq(order.seller, seller1);
        assertEq(order.totalPrice, PRODUCT_PRICE);
        assertTrue(order.status == Market3WLib.OrderStatus.Paid);

        Market3WLib.Product memory product = marketplace.getProduct(1);
        assertEq(product.stock, 9);
    }

    function test_FullOrderFlow() public {
        _registerSeller(seller1);
        _listProduct(seller1);

        vm.prank(buyer1);
        marketplace.purchaseWithETH{value: PRODUCT_PRICE}(1, 1, "shipping_info");

        vm.prank(seller1);
        marketplace.markShipped(1, "TRACK123");

        Market3WLib.Order memory order = marketplace.getOrder(1);
        assertTrue(order.status == Market3WLib.OrderStatus.Shipped);

        vm.prank(buyer1);
        marketplace.confirmDelivery(1);

        order = marketplace.getOrder(1);
        assertTrue(order.status == Market3WLib.OrderStatus.Delivered);

        uint256 sellerBalBefore = seller1.balance;

        vm.prank(buyer1);
        marketplace.completeOrder(1);

        order = marketplace.getOrder(1);
        assertTrue(order.status == Market3WLib.OrderStatus.Completed);

        uint256 expectedFee = (PRODUCT_PRICE * 250) / 10000;
        uint256 expectedSellerAmount = PRODUCT_PRICE - expectedFee;
        assertEq(seller1.balance - sellerBalBefore, expectedSellerAmount);
    }

    // ═══════════════════════════════════════════════
    //            CANCELLATION
    // ═══════════════════════════════════════════════

    function test_CancelOrder() public {
        _registerSeller(seller1);
        _listProduct(seller1);

        vm.prank(buyer1);
        marketplace.purchaseWithETH{value: PRODUCT_PRICE}(1, 1, "shipping_info");

        uint256 buyerBalBefore = buyer1.balance;

        vm.prank(buyer1);
        marketplace.cancelOrder(1);

        Market3WLib.Order memory order = marketplace.getOrder(1);
        assertTrue(order.status == Market3WLib.OrderStatus.Cancelled);

        assertEq(buyer1.balance - buyerBalBefore, PRODUCT_PRICE);

        Market3WLib.Product memory product = marketplace.getProduct(1);
        assertEq(product.stock, 10);
    }

    function test_RevertCancelAfterShipped() public {
        _registerSeller(seller1);
        _listProduct(seller1);

        vm.prank(buyer1);
        marketplace.purchaseWithETH{value: PRODUCT_PRICE}(1, 1, "info");

        vm.prank(seller1);
        marketplace.markShipped(1, "TRACK1");

        vm.prank(buyer1);
        vm.expectRevert("M3W: Cannot cancel");
        marketplace.cancelOrder(1);
    }

    // ═══════════════════════════════════════════════
    //            AUTO-COMPLETE
    // ═══════════════════════════════════════════════

    function test_AutoComplete() public {
        _registerSeller(seller1);
        _listProduct(seller1);

        vm.prank(buyer1);
        marketplace.purchaseWithETH{value: PRODUCT_PRICE}(1, 1, "info");

        vm.prank(seller1);
        marketplace.markShipped(1, "TRACK1");

        vm.warp(block.timestamp + 14 days + 1);

        uint256 sellerBalBefore = seller1.balance;

        marketplace.autoCompleteOrder(1);

        Market3WLib.Order memory order = marketplace.getOrder(1);
        assertTrue(order.status == Market3WLib.OrderStatus.Completed);

        uint256 expectedFee = (PRODUCT_PRICE * 250) / 10000;
        assertEq(seller1.balance - sellerBalBefore, PRODUCT_PRICE - expectedFee);
    }

    // ═══════════════════════════════════════════════
    //            DISPUTES
    // ═══════════════════════════════════════════════

    function test_DisputeFlowBuyerWins() public {
        _registerSeller(seller1);
        _listProduct(seller1);

        vm.prank(buyer1);
        marketplace.purchaseWithETH{value: PRODUCT_PRICE}(1, 1, "info");

        vm.prank(seller1);
        marketplace.markShipped(1, "TRACK1");

        vm.prank(buyer1);
        marketplace.openDispute(1, "Item not received", "ipfs://evidence");

        Market3WLib.Order memory order = marketplace.getOrder(1);
        assertTrue(order.status == Market3WLib.OrderStatus.Disputed);

        uint256 buyerBalBefore = buyer1.balance;

        vm.prank(admin);
        marketplace.resolveDisputeForBuyer(1, "Seller didnt provide tracking proof");

        assertEq(buyer1.balance - buyerBalBefore, PRODUCT_PRICE);
    }

    function test_DisputeFlowSplit() public {
        _registerSeller(seller1);
        _listProduct(seller1);

        vm.prank(buyer1);
        marketplace.purchaseWithETH{value: PRODUCT_PRICE}(1, 1, "info");

        vm.prank(seller1);
        marketplace.markShipped(1, "TRACK1");

        vm.prank(buyer1);
        marketplace.openDispute(1, "Damaged item", "ipfs://evidence");

        uint256 buyerBalBefore = buyer1.balance;
        uint256 sellerBalBefore = seller1.balance;

        vm.prank(admin);
        marketplace.resolveDisputeWithSplit(1, 5000, "Partial refund agreed");

        uint256 buyerAmount = (PRODUCT_PRICE * 5000) / 10000;
        uint256 remaining = PRODUCT_PRICE - buyerAmount;
        uint256 fee = (remaining * 250) / 10000;
        uint256 sellerAmount = remaining - fee;

        assertEq(buyer1.balance - buyerBalBefore, buyerAmount);
        assertEq(seller1.balance - sellerBalBefore, sellerAmount);
    }

    // ═══════════════════════════════════════════════
    //            REVIEWS
    // ═══════════════════════════════════════════════

    function test_LeaveReview() public {
        _completeFullFlow();

        vm.prank(buyer1);
        marketplace.leaveReview(1, 5, "Excellent product!");

        uint256 rating = marketplace.getSellerRating(seller1);
        assertEq(rating, 500);
    }

    function test_RespondToReview() public {
        _completeFullFlow();

        vm.prank(buyer1);
        marketplace.leaveReview(1, 4, "Good product");

        vm.prank(seller1);
        marketplace.respondToReview(1, "Thank you for your review!");
    }

    // ═══════════════════════════════════════════════
    //            ADMIN FUNCTIONS
    // ═══════════════════════════════════════════════

    function test_SetPlatformFee() public {
        vm.prank(admin);
        marketplace.setPlatformFee(500);
        assertEq(marketplace.platformFee(), 500);
    }

    function test_RevertFeeExceedsMax() public {
        vm.prank(admin);
        vm.expectRevert("M3W: Fee too high");
        marketplace.setPlatformFee(1001);
    }

    function test_BlacklistUser() public {
        vm.prank(moderator);
        marketplace.blacklistUser(buyer1);
        assertTrue(marketplace.blacklisted(buyer1));
    }

    function test_VerifySeller() public {
        _registerSeller(seller1);

        vm.prank(moderator);
        marketplace.verifySeller(seller1);

        Market3WLib.SellerProfile memory profile = marketplace.getSellerProfile(seller1);
        assertTrue(profile.isVerified);
    }

    function test_WithdrawPlatformFees() public {
        _completeFullFlow();

        address treasury = makeAddr("treasury");
        uint256 expectedFee = (PRODUCT_PRICE * 250) / 10000;

        vm.prank(admin);
        marketplace.withdrawPlatformFees(address(0), treasury);

        assertEq(treasury.balance, expectedFee);
    }

    // ═══════════════════════════════════════════════
    //            EDGE CASES
    // ═══════════════════════════════════════════════

    function test_RevertBuyOwnProduct() public {
        _registerSeller(seller1);
        _listProduct(seller1);
        vm.deal(seller1, 10 ether);

        vm.prank(seller1);
        vm.expectRevert("M3W: Cannot buy own product");
        marketplace.purchaseWithETH{value: PRODUCT_PRICE}(1, 1, "info");
    }

    function test_RevertInsufficientPayment() public {
        _registerSeller(seller1);
        _listProduct(seller1);

        vm.prank(buyer1);
        vm.expectRevert("M3W: Incorrect payment");
        marketplace.purchaseWithETH{value: 0.5 ether}(1, 1, "info");
    }

    function test_MultipleOrders() public {
        _registerSeller(seller1);
        _listProduct(seller1);

        vm.prank(buyer1);
        marketplace.purchaseWithETH{value: PRODUCT_PRICE}(1, 1, "info1");

        vm.prank(buyer2);
        marketplace.purchaseWithETH{value: PRODUCT_PRICE}(1, 1, "info2");

        assertEq(marketplace.getTotalOrders(), 2);

        uint256[] memory buyer1Orders = marketplace.getBuyerOrders(buyer1);
        assertEq(buyer1Orders.length, 1);
        assertEq(buyer1Orders[0], 1);
    }

    function test_BulkPurchase() public {
        _registerSeller(seller1);
        _listProduct(seller1);

        vm.prank(buyer1);
        marketplace.purchaseWithETH{value: PRODUCT_PRICE * 5}(1, 5, "info");

        Market3WLib.Product memory product = marketplace.getProduct(1);
        assertEq(product.stock, 5);
    }

    function test_SoldOutAfterPurchase() public {
        _registerSeller(seller1);
        _listProduct(seller1);

        vm.prank(buyer1);
        marketplace.purchaseWithETH{value: PRODUCT_PRICE * 10}(1, 10, "info");

        Market3WLib.Product memory product = marketplace.getProduct(1);
        assertEq(product.stock, 0);
        assertTrue(product.status == Market3WLib.ProductStatus.SoldOut);
    }

    // ═══════════════════════════════════════════════
    //            FUZZ TESTS
    // ═══════════════════════════════════════════════

    function testFuzz_PlatformFee(uint256 _fee) public {
        _fee = bound(_fee, 0, 1000);
        vm.prank(admin);
        marketplace.setPlatformFee(_fee);
        assertEq(marketplace.platformFee(), _fee);
    }

    function testFuzz_Purchase(uint256 _quantity) public {
        _registerSeller(seller1);
        _listProduct(seller1);

        _quantity = bound(_quantity, 1, 10);

        vm.prank(buyer1);
        marketplace.purchaseWithETH{value: PRODUCT_PRICE * _quantity}(
            1, _quantity, "info"
        );

        Market3WLib.Order memory order = marketplace.getOrder(1);
        assertEq(order.totalPrice, PRODUCT_PRICE * _quantity);
    }

    // ═══════════════════════════════════════════════
    //            HELPER FUNCTIONS
    // ═══════════════════════════════════════════════

    function _registerSeller(address _seller) internal {
        vm.prank(_seller);
        marketplace.registerSeller("TestStore", "Test store description", "ipfs://meta");
    }

    function _listProduct(address _seller) internal returns (uint256) {
        vm.prank(_seller);
        return marketplace.listProduct(
            "Test Product",
            "A test product description",
            "ipfs://img",
            "ipfs://meta",
            Market3WLib.Category.Electronics,
            PRODUCT_PRICE,
            10
        );
    }

    function _completeFullFlow() internal {
        _registerSeller(seller1);
        _listProduct(seller1);

        vm.prank(buyer1);
        marketplace.purchaseWithETH{value: PRODUCT_PRICE}(1, 1, "info");

        vm.prank(seller1);
        marketplace.markShipped(1, "TRACK1");

        vm.prank(buyer1);
        marketplace.confirmDelivery(1);

        vm.prank(buyer1);
        marketplace.completeOrder(1);
    }
}
SOLEOF

echo "✅ Market3W.t.sol creado"

# ═══════════════════════════════════════════════════════
# 8. CONFIG FILES
# ═══════════════════════════════════════════════════════

cat > foundry.toml << 'TOMLEOF'
[profile.default]
src = "contracts"
out = "out"
libs = ["lib"]
solc = "0.8.20"
optimizer = true
optimizer_runs = 200

[profile.default.fuzz]
runs = 1000

[rpc_endpoints]
mainnet = "${MAINNET_RPC_URL}"
polygon = "${POLYGON_RPC_URL}"
arbitrum = "${ARBITRUM_RPC_URL}"
base = "${BASE_RPC_URL}"
sepolia = "${SEPOLIA_RPC_URL}"

[etherscan]
mainnet = { key = "${ETHERSCAN_API_KEY}" }
polygon = { key = "${POLYGONSCAN_API_KEY}" }
arbitrum = { key = "${ARBISCAN_API_KEY}" }
base = { key = "${BASESCAN_API_KEY}" }
TOMLEOF

cat > .env.example << 'ENVEOF'
# ═══════════════════════════════════════════════
#          MARKET3W - Environment Variables
# ═══════════════════════════════════════════════

# Deployer
PRIVATE_KEY=0x_your_private_key_here

# RPC URLs
MAINNET_RPC_URL=https://eth-mainnet.g.alchemy.com/v2/YOUR_KEY
POLYGON_RPC_URL=https://polygon-mainnet.g.alchemy.com/v2/YOUR_KEY
ARBITRUM_RPC_URL=https://arb-mainnet.g.alchemy.com/v2/YOUR_KEY
BASE_RPC_URL=https://base-mainnet.g.alchemy.com/v2/YOUR_KEY
SEPOLIA_RPC_URL=https://eth-sepolia.g.alchemy.com/v2/YOUR_KEY

# API Keys (for contract verification)
ETHERSCAN_API_KEY=your_key
POLYGONSCAN_API_KEY=your_key
ARBISCAN_API_KEY=your_key
BASESCAN_API_KEY=your_key
ENVEOF

cat > .gitignore << 'GITEOF'
# Compiler files
cache/
out/

# Environment
.env

# Dependencies
lib/
node_modules/

# Coverage
lcov.info
coverage/

# Broadcast
broadcast/

# OS
.DS_Store
Thumbs.db
GITEOF

cat > README.md << 'MDEOF'
# 🛒 Market3W - Marketplace Descentralizado Web3

## Arquitectura
