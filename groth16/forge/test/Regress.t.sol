// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity ^0.8.25;

interface Vm {
    function readFile(string calldata) external view returns (string memory);
    function parseJsonString(string calldata, string calldata) external pure returns (string memory);
    function parseJsonStringArray(string calldata, string calldata) external pure returns (string[] memory);
    function parseBytes(string calldata) external pure returns (bytes memory);
    function parseBytes32(string calldata) external pure returns (bytes32);
    function getCode(string calldata) external view returns (bytes memory);
    function toString(uint256) external pure returns (string memory);
}

/// Regression set for the nbls Groth16 / BLS12-381 verifiers of the two fixtures: each fixture proof verifies, the two
/// re-encodings that are valid proofs of the same statement verify, and every single-field malformation the differential
/// corpus covers is rejected (EIP-2537 aliases and padding, infinity, negation, an order-3 point, public inputs at or
/// above r, wrong lengths).
contract Regress {
    Vm internal constant VM = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    uint256 internal constant R = 0x73eda753299d7d483339d80809a1d80553bda402fffe5bfeffffffff00000001;
    // BLS12-381 base field modulus p as the two words of its EIP-2537 encoding.
    uint256 internal constant P_HI = 0x000000000000000000000000000000001a0111ea397fe69a4b1ba7b6434bacd7;
    uint256 internal constant P_LO = 0x64774b84f38512bf6730d2a0f6b0f6241eabfffeb153ffffb9feffffffffaaab;
    uint256 internal constant CALL_GAS = 2_000_000;

    function deploy(string memory artifact) internal returns (address a) {
        bytes memory code = VM.getCode(artifact);
        assembly {
            a := create(0, add(code, 0x20), mload(code))
        }
        require(a != address(0), "deploy failed");
    }

    function load(string memory fixture) internal view returns (bytes memory proof, bytes32[] memory pubs) {
        string memory j = VM.readFile(string.concat("../fixtures/", fixture, "/proof.json"));
        proof = VM.parseBytes(VM.parseJsonString(j, ".proof"));
        string[] memory s = VM.parseJsonStringArray(j, ".public_inputs");
        pubs = new bytes32[](s.length);
        for (uint256 i = 0; i < s.length; i++) {
            pubs[i] = VM.parseBytes32(string.concat("0x", s[i]));
        }
    }

    function accepts(address v, bytes memory pr, bytes32[] memory pi) internal view returns (bool) {
        (bool s, bytes memory ret) =
            v.staticcall{gas: CALL_GAS}(abi.encodeWithSignature("verify(bytes,bytes32[])", pr, pi));
        return s && ret.length == 32 && abi.decode(ret, (uint256)) == 1;
    }

    function word(bytes memory b, uint256 i) internal pure returns (uint256 w) {
        assembly {
            w := mload(add(add(b, 0x20), mul(i, 0x20)))
        }
    }

    function set(bytes memory b, uint256 i, uint256 v) internal pure {
        assembly {
            mstore(add(add(b, 0x20), mul(i, 0x20)), v)
        }
    }

    /// Fp element at 64-byte slot k (words 2k, 2k+1) replaced by (hi, lo).
    function withFp(bytes memory proof, uint256 k, uint256 hi, uint256 lo) internal pure returns (bytes memory b) {
        b = bytes.concat(proof);
        set(b, 2 * k, hi);
        set(b, 2 * k + 1, lo);
    }

    /// p - v for a canonical nonzero Fp element (hi, lo).
    function negFp(uint256 hi, uint256 lo) internal pure returns (uint256, uint256) {
        unchecked {
            uint256 l = P_LO - lo;
            uint256 borrow = lo > P_LO ? 1 : 0;
            return (P_HI - hi - borrow, l);
        }
    }

    function reject(address v, bytes memory pr, bytes32[] memory pi, string memory what) internal view {
        require(!accepts(v, pr, pi), string.concat(what, " accepted"));
    }

    function check(string memory fixture, string memory artifact) internal {
        address v = deploy(artifact);
        (bytes memory proof, bytes32[] memory pubs) = load(fixture);
        require(accepts(v, proof, pubs), "valid proof rejected");

        // A at slots 0-1, B at 2-5 (x.c0, x.c1, y.c0, y.c1), C at 6-7.
        for (uint256 k = 0; k < 8; k++) {
            uint256 hi = word(proof, 2 * k);
            uint256 lo = word(proof, 2 * k + 1);
            string memory at = string.concat("Fp slot ", VM.toString(k));
            unchecked {
                uint256 l2 = lo + P_LO;
                uint256 c = l2 < lo ? 1 : 0;
                reject(v, withFp(proof, k, hi + P_HI + c, l2), pubs, string.concat(at, " plus p"));
            }
            reject(v, withFp(proof, k, P_HI, P_LO), pubs, string.concat(at, " eq p"));
            reject(v, withFp(proof, k, hi | (1 << 255), lo), pubs, string.concat(at, " padding byte 0"));
            reject(v, withFp(proof, k, hi | (1 << 128), lo), pubs, string.concat(at, " padding byte 15"));
            reject(v, withFp(proof, k, type(uint256).max, type(uint256).max), pubs, string.concat(at, " all ones"));
        }
        // Points: infinity, negation, the order-3 point (0, 2), x and y swapped.
        uint256[3] memory firstSlot = [uint256(0), 2, 6];
        uint256[3] memory nSlots = [uint256(2), 4, 2];
        for (uint256 q = 0; q < 3; q++) {
            bytes memory b = bytes.concat(proof);
            for (uint256 k = firstSlot[q]; k < firstSlot[q] + nSlots[q]; k++) {
                set(b, 2 * k, 0);
                set(b, 2 * k + 1, 0);
            }
            reject(v, b, pubs, string.concat("point ", VM.toString(q), " infinity"));
            if (q != 1) {
                uint256 ys = firstSlot[q] + 1;
                (uint256 nh, uint256 nl) = negFp(word(proof, 2 * ys), word(proof, 2 * ys + 1));
                reject(v, withFp(proof, ys, nh, nl), pubs, string.concat("point ", VM.toString(q), " negated"));
                b = withFp(proof, firstSlot[q], 0, 0);
                set(b, 2 * ys, 0);
                set(b, 2 * ys + 1, 2);
                reject(v, b, pubs, string.concat("point ", VM.toString(q), " order 3"));
                b = withFp(proof, firstSlot[q], word(proof, 2 * ys), word(proof, 2 * ys + 1));
                set(b, 2 * ys, word(proof, 2 * firstSlot[q]));
                set(b, 2 * ys + 1, word(proof, 2 * firstSlot[q] + 1));
                reject(v, b, pubs, string.concat("point ", VM.toString(q), " x and y swapped"));
            }
        }
        // (-A, -B) is a valid proof of the same statement: e(-A, -B) = e(A, B).
        {
            (uint256 ah, uint256 al) = negFp(word(proof, 2), word(proof, 3));
            bytes memory b = withFp(proof, 1, ah, al);
            (uint256 h0, uint256 l0) = negFp(word(proof, 8), word(proof, 9));
            (uint256 h1, uint256 l1) = negFp(word(proof, 10), word(proof, 11));
            set(b, 8, h0);
            set(b, 9, l0);
            set(b, 10, h1);
            set(b, 11, l1);
            require(accepts(v, b, pubs), "(-A, -B) rejected");
        }
        for (uint256 i = 0; i < pubs.length; i++) {
            bytes32[] memory pi = new bytes32[](pubs.length);
            for (uint256 j = 0; j < pubs.length; j++) {
                pi[j] = pubs[j];
            }
            pi[i] = bytes32(uint256(pubs[i]) + R);
            reject(v, proof, pi, string.concat("input ", VM.toString(i), " plus r"));
            pi[i] = bytes32(R);
            reject(v, proof, pi, string.concat("input ", VM.toString(i), " eq r"));
            pi[i] = bytes32(addmod(uint256(pubs[i]), 1, R));
            reject(v, proof, pi, string.concat("input ", VM.toString(i), " plus one"));
        }
        bytes32[] memory fewer = new bytes32[](pubs.length - 1);
        for (uint256 j = 0; j < fewer.length; j++) {
            fewer[j] = pubs[j];
        }
        reject(v, proof, fewer, "one input fewer");
        bytes32[] memory more = new bytes32[](pubs.length + 1);
        for (uint256 j = 0; j < pubs.length; j++) {
            more[j] = pubs[j];
        }
        reject(v, proof, more, "one input more");
        reject(v, bytes.concat(proof, bytes1(0)), pubs, "proof plus one byte");
        bytes memory shorter = new bytes(511);
        for (uint256 j = 0; j < 511; j++) {
            shorter[j] = proof[j];
        }
        reject(v, shorter, pubs, "proof minus one byte");
    }

    function test_smoke() public {
        check("smoke", "SmokeVerifier.sol:SmokeVerifier");
    }

    function test_howl_withdraw() public {
        check("howl_withdraw", "WithdrawVerifier.sol:WithdrawVerifier");
    }
}
