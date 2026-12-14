// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity ^0.8.25;

interface Vm {
    function readFileBinary(string calldata) external view returns (bytes memory);
    function getCode(string calldata) external view returns (bytes memory);
    function toString(uint256) external pure returns (string memory);
}

/// Regression set for both bb 5.3.0 Solidity UltraHonk verifiers (default and --optimized) of honk/circuit, built
/// from the committed proof: the proof verifies, and every single-field malformation the differential corpus covers
/// is rejected. Each case names the 32-byte word it changes.
contract HonkRegress {
    Vm internal constant VM = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    uint256 internal constant Q = 21888242871839275222246405745257275088696311157297823662689037894645226208583;
    uint256 internal constant R = 21888242871839275222246405745257275088548364400416034343698204186575808495617;
    uint256 internal constant CALL_GAS = 5_000_000;
    uint256 internal constant PAIRING_LIMBS = 8;
    // Word indices of G1 x coordinates in the log_n = 5 ZK layout (honk/tools/honk.py, layout()).
    uint256[16] internal G1X = [uint256(8), 10, 12, 14, 16, 18, 20, 22, 24, 26, 117, 119, 121, 123, 125, 127];
    uint256 internal constant SHPLONK_Q = 138;
    uint256 internal constant KZG_QUOTIENT = 140;

    address[2] internal verifiers;
    bytes internal proof;
    bytes32[] internal pubs;

    function setUp() public {
        verifiers[0] = deploy("HonkStd.sol:HonkVerifier");
        verifiers[1] = deploy("HonkOpt.sol:HonkVerifier");
        proof = VM.readFileBinary("../fixtures/proof");
        bytes memory p = VM.readFileBinary("../fixtures/public_inputs");
        for (uint256 i = 0; i < p.length / 32; i++) {
            bytes32 w;
            assembly {
                w := mload(add(add(p, 0x20), mul(i, 0x20)))
            }
            pubs.push(w);
        }
    }

    function deploy(string memory artifact) internal returns (address a) {
        bytes memory code = VM.getCode(artifact);
        assembly {
            a := create(0, add(code, 0x20), mload(code))
        }
        require(a != address(0), "deploy failed");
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

    function withWord(uint256 i, uint256 v) internal view returns (bytes memory b) {
        b = bytes.concat(proof);
        assembly {
            mstore(add(add(b, 0x20), mul(i, 0x20)), v)
        }
    }

    function rejectBoth(bytes memory pr, bytes32[] memory pi, string memory what) internal view {
        for (uint256 k = 0; k < 2; k++) {
            require(!accepts(verifiers[k], pr, pi), string.concat(what, " accepted by verifier ", VM.toString(k)));
        }
    }

    function isG1(uint256 i) internal view returns (bool) {
        for (uint256 k = 0; k < G1X.length; k++) {
            if (i == G1X[k] || i == G1X[k] + 1) return true;
        }
        return i >= SHPLONK_Q;
    }

    function test_valid_accepted() public view {
        for (uint256 k = 0; k < 2; k++) {
            require(accepts(verifiers[k], proof, pubs), "valid proof rejected");
        }
    }

    function test_every_word_noncanonical_rejected() public view {
        uint256 n = proof.length / 32;
        for (uint256 i = 0; i < n; i++) {
            uint256 v = word(proof, i);
            string memory at = string.concat("word ", VM.toString(i));
            if (i < PAIRING_LIMBS) {
                rejectBoth(withWord(i, i % 2 == 0 ? 1 << 136 : 1 << 120), pubs, string.concat(at, " limb overflow"));
            } else {
                uint256 m = isG1(i) ? Q : R;
                if (v <= type(uint256).max - m) rejectBoth(withWord(i, v + m), pubs, string.concat(at, " plus modulus"));
                rejectBoth(withWord(i, m), pubs, string.concat(at, " eq modulus"));
            }
            rejectBoth(withWord(i, type(uint256).max), pubs, string.concat(at, " all ones"));
        }
    }

    function test_every_commitment_malformed_rejected() public view {
        uint256[18] memory xs;
        for (uint256 k = 0; k < 16; k++) {
            xs[k] = G1X[k];
        }
        xs[16] = SHPLONK_Q;
        xs[17] = KZG_QUOTIENT;
        for (uint256 k = 0; k < 18; k++) {
            uint256 i = xs[k];
            uint256 x = word(proof, i);
            uint256 y = word(proof, i + 1);
            string memory at = string.concat("commitment at word ", VM.toString(i));
            bytes memory b = withWord(i, 0);
            assembly {
                mstore(add(add(b, 0x20), mul(add(i, 1), 0x20)), 0)
            }
            rejectBoth(b, pubs, string.concat(at, " infinity"));
            rejectBoth(withWord(i + 1, Q - y), pubs, string.concat(at, " negated"));
            rejectBoth(withWord(i + 1, addmod(y, 1, Q)), pubs, string.concat(at, " off curve"));
            b = withWord(i, y);
            assembly {
                mstore(add(add(b, 0x20), mul(add(i, 1), 0x20)), x)
            }
            rejectBoth(b, pubs, string.concat(at, " x and y swapped"));
        }
    }

    function test_public_inputs_and_lengths_rejected() public view {
        for (uint256 i = 0; i < pubs.length; i++) {
            bytes32[] memory pi = new bytes32[](pubs.length);
            for (uint256 j = 0; j < pubs.length; j++) {
                pi[j] = pubs[j];
            }
            pi[i] = bytes32(uint256(pubs[i]) + R);
            rejectBoth(proof, pi, "public input plus r");
            pi[i] = bytes32(R);
            rejectBoth(proof, pi, "public input eq r");
            pi[i] = bytes32(addmod(uint256(pubs[i]), 1, R));
            rejectBoth(proof, pi, "public input plus one");
        }
        bytes32[] memory fewer = new bytes32[](pubs.length - 1);
        for (uint256 j = 0; j < fewer.length; j++) {
            fewer[j] = pubs[j];
        }
        rejectBoth(proof, fewer, "one public input fewer");
        bytes32[] memory more = new bytes32[](pubs.length + 1);
        for (uint256 j = 0; j < pubs.length; j++) {
            more[j] = pubs[j];
        }
        rejectBoth(proof, more, "one public input more");
        rejectBoth(bytes.concat(proof, bytes1(0)), pubs, "proof plus one byte");
        rejectBoth(bytes.concat(proof, bytes32(0)), pubs, "proof plus one word");
        bytes memory shorter = new bytes(proof.length - 32);
        for (uint256 j = 0; j < shorter.length; j++) {
            shorter[j] = proof[j];
        }
        rejectBoth(shorter, pubs, "proof minus one word");
    }
}
