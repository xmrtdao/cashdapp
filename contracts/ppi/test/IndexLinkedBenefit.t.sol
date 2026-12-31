// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "../src/IndexLinkedBenefit.sol";

interface Vm {
    function addr(uint256 privateKey) external returns (address);
    function sign(uint256 privateKey, bytes32 digest) external returns (uint8 v, bytes32 r, bytes32 s);
    function warp(uint256 timestamp) external;
    function expectRevert(bytes calldata) external;
}

contract IndexLinkedBenefitTest {
    Vm private constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    uint256 private constant KEY1 = 0xA11CE;
    uint256 private constant KEY2 = 0xB0B;
    address private signer1;
    address private signer2;
    address private owner = address(0xA0);
    PPIRegistry private registry;
    IndexLinkedBenefit private benefit;

    bytes32 private constant BASKET = keccak256("US_GROCERY_BASKET_V1");
    bytes32 private constant GEO = keccak256("US_TX_HOUSTON_METRO");

    function setUp() public {
        vm.warp(1_700_000_000);
        signer1 = vm.addr(KEY1);
        signer2 = vm.addr(KEY2);
        address[] memory publishers = new address[](2);
        if (signer1 < signer2) {
            publishers[0] = signer1; publishers[1] = signer2;
        } else {
            publishers[0] = signer2; publishers[1] = signer1;
        }
        registry = new PPIRegistry(owner, publishers, 2);
        benefit = new IndexLinkedBenefit(
            registry, BASKET, GEO, 100_000_000, 10_000e6,
            8_000, 15_000, 30 days
        );
    }

    function test_QuorumPublicationAndIndexation() public {
        PPIRegistry.Publication memory p = _publication(1, 115_000_000);
        bytes[] memory sigs = _sign(p);
        registry.publish(p, sigs);
        (uint256 adjusted, uint64 version, uint128 index) = benefit.previewAdjustedLimit();
        require(adjusted == 11_500e6, "15 percent adjustment");
        require(version == 1 && index == 115_000_000, "publication metadata");
    }

    function test_CapLimitsAdjustment() public {
        PPIRegistry.Publication memory p = _publication(1, 200_000_000);
        registry.publish(p, _sign(p));
        (uint256 adjusted,,) = benefit.previewAdjustedLimit();
        require(adjusted == 15_000e6, "maximum cap");
    }

    function test_FloorLimitsAdjustment() public {
        PPIRegistry.Publication memory p = _publication(1, 50_000_000);
        registry.publish(p, _sign(p));
        (uint256 adjusted,,) = benefit.previewAdjustedLimit();
        require(adjusted == 8_000e6, "minimum floor");
    }

    function test_RejectsSinglePublisher() public {
        PPIRegistry.Publication memory p = _publication(1, 110_000_000);
        bytes[] memory sigs = new bytes[](1);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(KEY1, registry.publicationDigest(p));
        sigs[0] = abi.encodePacked(r, s, v);
        vm.expectRevert(abi.encodeWithSelector(PPIRegistry.InsufficientSignatures.selector));
        registry.publish(p, sigs);
    }

    function test_RejectsReplayVersion() public {
        PPIRegistry.Publication memory p = _publication(1, 110_000_000);
        bytes[] memory signatures = _sign(p);
        registry.publish(p, signatures);

        // Prepare all arguments before expectRevert: _sign() calls the registry
        // to obtain the EIP-712 digest, and that must not consume the expectation.
        vm.expectRevert(abi.encodeWithSelector(PPIRegistry.VersionMismatch.selector));
        registry.publish(p, signatures);
    }

    function test_RejectsExpiredPublication() public {
        PPIRegistry.Publication memory p = _publication(1, 110_000_000);
        p.validUntil = uint64(block.timestamp + 1);
        registry.publish(p, _sign(p));
        vm.warp(block.timestamp + 2);
        vm.expectRevert(abi.encodeWithSelector(IndexLinkedBenefit.IndexExpired.selector));
        benefit.previewAdjustedLimit();
    }

    function _publication(uint64 version, uint128 value) private view returns (PPIRegistry.Publication memory p) {
        p = PPIRegistry.Publication({
            basketId: BASKET,
            geographyId: GEO,
            indexValue: value,
            version: version,
            observedAt: uint64(block.timestamp - 1),
            publishedAt: uint64(block.timestamp),
            validUntil: uint64(block.timestamp + 7 days),
            methodologyHash: keccak256("methodology-v1"),
            sourceSetHash: keccak256("source-set-commitment")
        });
    }

    function _sign(PPIRegistry.Publication memory p) private returns (bytes[] memory sigs) {
        bytes32 digest = registry.publicationDigest(p);
        sigs = new bytes[](2);
        address a = vm.addr(KEY1);
        address b = vm.addr(KEY2);
        (uint8 v1, bytes32 r1, bytes32 s1) = vm.sign(KEY1, digest);
        (uint8 v2, bytes32 r2, bytes32 s2) = vm.sign(KEY2, digest);
        if (a < b) {
            sigs[0] = abi.encodePacked(r1, s1, v1);
            sigs[1] = abi.encodePacked(r2, s2, v2);
        } else {
            sigs[0] = abi.encodePacked(r2, s2, v2);
            sigs[1] = abi.encodePacked(r1, s1, v1);
        }
    }
}
