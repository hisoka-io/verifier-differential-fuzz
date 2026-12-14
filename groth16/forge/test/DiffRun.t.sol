// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity ^0.8.25;

interface Vm {
    function envString(string calldata) external view returns (string memory);
    function envOr(string calldata, string calldata) external view returns (string memory);
    function envOr(string calldata, uint256) external view returns (uint256);
    function readLine(string calldata) external view returns (string memory);
    function writeLine(string calldata, string calldata) external;
    function parseBytes(string calldata) external pure returns (bytes memory);
    function getCode(string calldata) external view returns (bytes memory);
    function toString(uint256) external pure returns (string memory);
}

/// Replays a corpus against two Solidity Groth16 verifiers of the same key: the nbls verifier
/// (verify(bytes,bytes32[])) and the snarkjs BLS12-381 verifier (verifyProof(uint256[4],uint256[8],uint256[4],uint256[N])).
/// Inputs (env): G16_DIR holding ids, nbls.cd and snarkjs.cd (one ABI argument blob per line, "-" when the case has no
/// encoding in that ABI), G16_NBLS and G16_SNARKJS (artifact names), G16_SNARKJS_SIG (full signature).
/// Output: G16_DIR/nbls-sol.tsv and G16_DIR/snarkjs-sol.tsv with id, verdict (1, 0 or na), how, gas used by the call.
/// A verdict is 1 only for a successful call that returns exactly 32 bytes equal to 1.
contract DiffRun {
    Vm internal constant VM = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    uint256 internal constant CALL_GAS = 10_000_000;

    function deploy(string memory artifact) internal returns (address a) {
        bytes memory code = VM.getCode(artifact);
        assembly {
            a := create(0, add(code, 0x20), mload(code))
        }
        require(a != address(0), "deploy failed");
    }

    /// Gas is read around a bare staticcall with no output area and its input already in memory, so it counts the
    /// call and the callee only, never caller memory growth, which depends on what the replay did before.
    function callv(address v, bytes memory cd) internal view returns (string memory line) {
        bool s;
        uint256 used;
        bytes memory ret;
        assembly {
            let g0 := gas()
            s := staticcall(CALL_GAS, v, add(cd, 0x20), mload(cd), 0, 0)
            used := sub(g0, gas())
            ret := mload(0x40)
            mstore(ret, returndatasize())
            returndatacopy(add(ret, 0x20), 0, returndatasize())
            mstore(0x40, add(add(ret, 0x20), and(add(returndatasize(), 31), not(31))))
        }
        string memory verdict = "0";
        string memory how = "false";
        if (!s) {
            how = "revert";
        } else if (ret.length != 32) {
            how = "retlen";
        } else if (abi.decode(ret, (uint256)) == 1) {
            verdict = "1";
            how = "true";
        }
        line = string.concat(verdict, "\t", how, "\t", VM.toString(used));
    }

    address internal nbls;
    address internal snark;
    bytes4 internal selN;
    bytes4 internal selS;
    string internal ids;
    string internal cdN;
    string internal cdS;
    string internal outN;
    string internal outS;

    function test_replay() public {
        string memory dir = VM.envOr("G16_DIR", string(""));
        if (bytes(dir).length == 0) return; // replay runs only when a corpus is given
        // REPLAY_PAD_WORDS grows memory before the replay; scripts/gas-determinism.sh checks gas does not move.
        uint256 pad = VM.envOr("REPLAY_PAD_WORDS", uint256(0));
        assembly {
            if pad {
                mstore(add(mload(0x40), mul(pad, 32)), 0)
            }
        }
        nbls = deploy(VM.envString("G16_NBLS"));
        snark = deploy(VM.envString("G16_SNARKJS"));
        selN = bytes4(keccak256("verify(bytes,bytes32[])"));
        selS = bytes4(keccak256(bytes(VM.envString("G16_SNARKJS_SIG"))));
        ids = string.concat(dir, "/ids");
        cdN = string.concat(dir, "/nbls.cd");
        cdS = string.concat(dir, "/snarkjs.cd");
        outN = string.concat(dir, "/nbls-sol.tsv");
        outS = string.concat(dir, "/snarkjs-sol.tsv");
        while (step()) {}
    }

    /// One case; restores the free memory pointer so memory does not grow with the corpus.
    function step() internal returns (bool more) {
        uint256 fmp;
        assembly {
            fmp := mload(0x40)
        }
        string memory id = VM.readLine(ids);
        more = bytes(id).length != 0;
        if (more) {
            string memory n = VM.readLine(cdN);
            string memory s = VM.readLine(cdS);
            VM.writeLine(outN, string.concat(id, "\t", callv(nbls, abi.encodePacked(selN, VM.parseBytes(n)))));
            if (keccak256(bytes(s)) == keccak256("-")) {
                VM.writeLine(outS, string.concat(id, "\tna\tabi\t0"));
            } else {
                VM.writeLine(outS, string.concat(id, "\t", callv(snark, abi.encodePacked(selS, VM.parseBytes(s)))));
            }
        }
        assembly {
            mstore(0x40, fmp)
        }
    }
}
