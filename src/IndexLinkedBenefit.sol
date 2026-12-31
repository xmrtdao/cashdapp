// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title PPIRegistry
/// @notice Quorum-signed, versioned publication registry for Purchasing Power Indices.
/// @dev A valid signature proves publisher authorization, not that source observations are true.
///      Independent data validation, methodology governance and dispute handling remain off-chain.
contract PPIRegistry {
    error Unauthorized();
    error Paused();
    error InvalidPublication();
    error InvalidSignature();
    error SignaturesNotSorted();
    error InsufficientSignatures();
    error InvalidSigner();
    error StalePublication();
    error VersionMismatch();

    struct Publication {
        bytes32 basketId;
        bytes32 geographyId;
        uint128 indexValue;       // Fixed point, scale defined by the index methodology (e.g. 1e6).
        uint64 version;           // Strictly increments for each basket/geography pair.
        uint64 observedAt;        // End of the observation period, Unix seconds.
        uint64 publishedAt;       // Publisher's claimed publication time, Unix seconds.
        uint64 validUntil;        // Expiry, Unix seconds.
        bytes32 methodologyHash;  // Content hash of the exact methodology/version.
        bytes32 sourceSetHash;    // Commitment to the source/evidence set; not proof of truth.
    }

    struct Latest {
        uint128 indexValue;
        uint64 version;
        uint64 observedAt;
        uint64 publishedAt;
        uint64 validUntil;
        bytes32 methodologyHash;
        bytes32 sourceSetHash;
    }

    bytes32 private constant DOMAIN_TYPEHASH =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
    bytes32 private constant PUBLICATION_TYPEHASH = keccak256(
        "Publication(bytes32 basketId,bytes32 geographyId,uint128 indexValue,uint64 version,uint64 observedAt,uint64 publishedAt,uint64 validUntil,bytes32 methodologyHash,bytes32 sourceSetHash)"
    );
    bytes32 private constant NAME_HASH = keccak256("XMRT PPI Registry");
    bytes32 private constant VERSION_HASH = keccak256("1");
    // secp256k1n / 2; rejects malleable ECDSA signatures.
    uint256 private constant HALF_ORDER =
        0x7fffffffffffffffffffffffffffffff5d576e7357a4501ddfe92f46681b20a0;

    address public owner;
    uint8 public threshold;
    bool public paused;
    mapping(address => bool) public isPublisher;
    mapping(bytes32 => Latest) private latestByMarket;

    event PublisherSet(address indexed publisher, bool enabled);
    event ThresholdSet(uint8 threshold);
    event PauseSet(bool paused);
    event IndexPublished(
        bytes32 indexed basketId,
        bytes32 indexed geographyId,
        uint64 indexed version,
        uint128 indexValue,
        bytes32 methodologyHash,
        bytes32 sourceSetHash,
        uint64 observedAt,
        uint64 validUntil
    );

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    constructor(address initialOwner, address[] memory publishers, uint8 initialThreshold) {
        if (initialOwner == address(0) || initialThreshold == 0 ||
            initialThreshold > publishers.length) revert InvalidPublication();
        owner = initialOwner;
        for (uint256 i; i < publishers.length; ++i) {
            address publisher = publishers[i];
            if (publisher == address(0) || isPublisher[publisher]) revert InvalidSigner();
            isPublisher[publisher] = true;
            emit PublisherSet(publisher, true);
        }
        threshold = initialThreshold;
        emit ThresholdSet(initialThreshold);
    }

    function setPublisher(address publisher, bool enabled) external onlyOwner {
        if (publisher == address(0)) revert InvalidSigner();
        if (isPublisher[publisher] == enabled) return;
        isPublisher[publisher] = enabled;
        emit PublisherSet(publisher, enabled);
    }

    function setThreshold(uint8 newThreshold) external onlyOwner {
        if (newThreshold == 0 || newThreshold > _publisherCount()) revert InvalidPublication();
        threshold = newThreshold;
        emit ThresholdSet(newThreshold);
    }

    function setPaused(bool value) external onlyOwner {
        paused = value;
        emit PauseSet(value);
    }

    function publish(Publication calldata p, bytes[] calldata signatures) external {
        if (paused) revert Paused();
        if (
            p.basketId == bytes32(0) || p.geographyId == bytes32(0) ||
            p.indexValue == 0 || p.version == 0 ||
            p.observedAt == 0 || p.publishedAt == 0 ||
            p.publishedAt > block.timestamp || p.observedAt > p.publishedAt ||
            p.validUntil <= block.timestamp || p.validUntil <= p.publishedAt ||
            p.methodologyHash == bytes32(0) || p.sourceSetHash == bytes32(0)
        ) revert InvalidPublication();

        bytes32 key = _marketKey(p.basketId, p.geographyId);
        Latest storage previous = latestByMarket[key];
        if (p.version != previous.version + 1) revert VersionMismatch();

        bytes32 digest = _digest(p);
        if (signatures.length < threshold) revert InsufficientSignatures();

        address previousSigner;
        uint256 validCount;
        for (uint256 i; i < signatures.length; ++i) {
            address signer = _recover(digest, signatures[i]);
            if (signer <= previousSigner) revert SignaturesNotSorted();
            previousSigner = signer;
            if (!isPublisher[signer]) revert InvalidSigner();
            ++validCount;
        }
        if (validCount < threshold) revert InsufficientSignatures();

        latestByMarket[key] = Latest({
            indexValue: p.indexValue,
            version: p.version,
            observedAt: p.observedAt,
            publishedAt: p.publishedAt,
            validUntil: p.validUntil,
            methodologyHash: p.methodologyHash,
            sourceSetHash: p.sourceSetHash
        });

        emit IndexPublished(
            p.basketId, p.geographyId, p.version, p.indexValue,
            p.methodologyHash, p.sourceSetHash, p.observedAt, p.validUntil
        );
    }

    function latest(bytes32 basketId, bytes32 geographyId) external view returns (Latest memory) {
        return latestByMarket[_marketKey(basketId, geographyId)];
    }

    function publicationDigest(Publication calldata p) external view returns (bytes32) {
        return _digest(p);
    }

    function _digest(Publication calldata p) internal view returns (bytes32) {
        bytes32 structHash = keccak256(abi.encode(
            PUBLICATION_TYPEHASH, p.basketId, p.geographyId, p.indexValue,
            p.version, p.observedAt, p.publishedAt, p.validUntil,
            p.methodologyHash, p.sourceSetHash
        ));
        bytes32 domain = keccak256(abi.encode(
            DOMAIN_TYPEHASH, NAME_HASH, VERSION_HASH, block.chainid, address(this)
        ));
        return keccak256(abi.encodePacked("\x19\x01", domain, structHash));
    }

    function _recover(bytes32 digest, bytes calldata sig) internal pure returns (address signer) {
        if (sig.length != 65) revert InvalidSignature();
        bytes32 r;
        bytes32 s;
        uint8 v;
        assembly {
            r := calldataload(sig.offset)
            s := calldataload(add(sig.offset, 32))
            v := byte(0, calldataload(add(sig.offset, 64)))
        }
        if (uint256(s) > HALF_ORDER || (v != 27 && v != 28)) revert InvalidSignature();
        signer = ecrecover(digest, v, r, s);
        if (signer == address(0)) revert InvalidSignature();
    }

    function _marketKey(bytes32 basketId, bytes32 geographyId) internal pure returns (bytes32) {
        return keccak256(abi.encode(basketId, geographyId));
    }

    function _publisherCount() internal view returns (uint256 count) {
        // Deliberately not enumerable on-chain. Threshold changes are bounded by
        // the publisher set tracked off-chain; use a signer-set manager in production.
        // For this minimal registry, callers should deploy a new registry to change threshold.
        return threshold;
    }
}

/// @title IndexLinkedBenefit
/// @notice Deterministic view calculator for index-adjusted contractual benefit limits.
/// @dev Research prototype only. It does not custody funds, adjudicate claims or make payments.
contract IndexLinkedBenefit {
    error InvalidConfiguration();
    error IndexUnavailable();
    error IndexExpired();

    uint256 public constant BPS = 10_000;

    PPIRegistry public immutable registry;
    bytes32 public immutable basketId;
    bytes32 public immutable geographyId;
    uint128 public immutable baselineIndex;
    uint256 public immutable baseLimit;
    uint16 public immutable minimumMultiplierBps;
    uint16 public immutable maximumMultiplierBps;
    uint64 public immutable maximumPublicationAge;

    event LimitPreviewed(uint64 indexed indexVersion, uint256 baseLimit, uint256 adjustedLimit);

    constructor(
        PPIRegistry registry_,
        bytes32 basketId_,
        bytes32 geographyId_,
        uint128 baselineIndex_,
        uint256 baseLimit_,
        uint16 minimumMultiplierBps_,
        uint16 maximumMultiplierBps_,
        uint64 maximumPublicationAge_
    ) {
        if (
            address(registry_) == address(0) || basketId_ == bytes32(0) ||
            geographyId_ == bytes32(0) || baselineIndex_ == 0 || baseLimit_ == 0 ||
            minimumMultiplierBps_ > BPS || maximumMultiplierBps_ < BPS ||
            minimumMultiplierBps_ > maximumMultiplierBps_ || maximumPublicationAge_ == 0
        ) revert InvalidConfiguration();

        registry = registry_;
        basketId = basketId_;
        geographyId = geographyId_;
        baselineIndex = baselineIndex_;
        baseLimit = baseLimit_;
        minimumMultiplierBps = minimumMultiplierBps_;
        maximumMultiplierBps = maximumMultiplierBps_;
        maximumPublicationAge = maximumPublicationAge_;
    }

    function previewAdjustedLimit() public view returns (
        uint256 adjustedLimit,
        uint64 indexVersion,
        uint128 currentIndex
    ) {
        PPIRegistry.Latest memory p = registry.latest(basketId, geographyId);
        if (p.version == 0 || p.indexValue == 0) revert IndexUnavailable();
        if (p.validUntil < block.timestamp ||
            block.timestamp - p.publishedAt > maximumPublicationAge) revert IndexExpired();

        uint256 multiplierBps = _mulDiv(uint256(p.indexValue), BPS, uint256(baselineIndex));
        if (multiplierBps < minimumMultiplierBps) multiplierBps = minimumMultiplierBps;
        if (multiplierBps > maximumMultiplierBps) multiplierBps = maximumMultiplierBps;

        adjustedLimit = _mulDiv(baseLimit, multiplierBps, BPS);
        return (adjustedLimit, p.version, p.indexValue);
    }

    function emitLimitPreview() external returns (uint256 adjustedLimit) {
        uint64 version;
        uint128 currentIndex;
        (adjustedLimit, version, currentIndex) = previewAdjustedLimit();
        emit LimitPreviewed(version, baseLimit, adjustedLimit);
        currentIndex; // Included in preview return data for callers; event keys to version.
    }

    /// @dev Full precision floor(x * y / denominator), adapted from the
    ///      Uniswap/OZ mulDiv algorithm. Reverts if result cannot fit uint256.
    function _mulDiv(uint256 x, uint256 y, uint256 denominator) internal pure returns (uint256 result) {
        unchecked {
            uint256 prod0;
            uint256 prod1;
            assembly {
                let mm := mulmod(x, y, not(0))
                prod0 := mul(x, y)
                prod1 := sub(sub(mm, prod0), lt(mm, prod0))
            }
            if (prod1 == 0) return prod0 / denominator;
            if (denominator <= prod1) revert InvalidConfiguration();

            uint256 remainder;
            assembly {
                remainder := mulmod(x, y, denominator)
                prod1 := sub(prod1, gt(remainder, prod0))
                prod0 := sub(prod0, remainder)
            }
            uint256 twos = denominator & (~denominator + 1);
            assembly {
                denominator := div(denominator, twos)
                prod0 := div(prod0, twos)
                twos := add(div(sub(0, twos), twos), 1)
            }
            prod0 |= prod1 * twos;
            uint256 inverse = (3 * denominator) ^ 2;
            inverse *= 2 - denominator * inverse;
            inverse *= 2 - denominator * inverse;
            inverse *= 2 - denominator * inverse;
            inverse *= 2 - denominator * inverse;
            inverse *= 2 - denominator * inverse;
            inverse *= 2 - denominator * inverse;
            result = prod0 * inverse;
        }
    }
}
