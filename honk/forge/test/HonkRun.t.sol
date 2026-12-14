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

/// Replays a corpus against the two Solidity UltraHonk verifiers bb writes for one key (default and --optimized),
/// both verify(bytes,bytes32[]). Env: HONK_DIR with ids and honk.cd (one ABI argument blob per line).
/// Output: HONK_DIR/std-sol.tsv and HONK_DIR/opt-sol.tsv with id, verdict, how (true, false, revert, retlen) and
/// the gas used by the call. A verdict is 1 only for a successful call returning exactly 32 bytes equal to 1.
contract HonkRun {
    Vm internal constant VM = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    uint256 internal constant CALL_GAS = 30_000_000;
    bytes4 internal constant SEL = bytes4(keccak256("verify(bytes,bytes32[])"));

    address internal std;
    address internal opt;
    string internal ids;
    string internal cd;
    string internal outStd;
    string internal outOpt;

    function deploy(string memory artifact) internal returns (address a) {
        bytes memory code = VM.getCode(artifact);
        assembly {
            a := create(0, add(code, 0x20), mload(code))
        }
        require(a != address(0), "deploy failed");
    }

    /// Gas is read around a bare staticcall with no output area and its input already in memory, so it counts the
    /// call and the callee only, never caller memory growth, which depends on what the replay did before.
    function callv(address v, bytes memory data) internal view returns (string memory line) {
        bool s;
        uint256 used;
        bytes memory ret;
        assembly {
            let g0 := gas()
            s := staticcall(CALL_GAS, v, add(data, 0x20), mload(data), 0, 0)
            used := sub(g0, gas())
            ret := mload(0x40)
            mstore(ret, returndatasize())
            returndatacopy(add(ret, 0x20), 0, returndatasize())
            mstore(0x40, add(add(ret, 0x20), and(add(returndatasize(), 31), not(31))))
        }
        string memory verdict = "0";
        string memory how = "false";
        if (!s) {
            how = ret.length >= 4 ? string.concat("revert:", VM.toString(uint256(uint32(bytes4(ret))))) : "revert";
        } else if (ret.length != 32) {
            how = "retlen";
        } else if (abi.decode(ret, (uint256)) == 1) {
            verdict = "1";
            how = "true";
        }
        line = string.concat(verdict, "\t", how, "\t", VM.toString(used));
    }

    function test_replay() public {
        string memory dir = VM.envOr("HONK_DIR", string(""));
        if (bytes(dir).length == 0) return; // replay runs only when a corpus is given
        // REPLAY_PAD_WORDS grows memory before the replay; scripts/gas-determinism.sh checks gas does not move.
        uint256 pad = VM.envOr("REPLAY_PAD_WORDS", uint256(0));
        assembly {
            if pad {
                mstore(add(mload(0x40), mul(pad, 32)), 0)
            }
        }
        std = deploy("HonkStd.sol:HonkVerifier");
        opt = deploy("HonkOpt.sol:HonkVerifier");
        ids = string.concat(dir, "/ids");
        cd = string.concat(dir, "/honk.cd");
        outStd = string.concat(dir, "/std-sol.tsv");
        outOpt = string.concat(dir, "/opt-sol.tsv");
        while (step()) {}
    }

    function step() internal returns (bool more) {
        uint256 fmp;
        assembly {
            fmp := mload(0x40)
        }
        string memory id = VM.readLine(ids);
        more = bytes(id).length != 0;
        if (more) {
            bytes memory data = abi.encodePacked(SEL, VM.parseBytes(VM.readLine(cd)));
            VM.writeLine(outStd, string.concat(id, "\t", callv(std, data)));
            VM.writeLine(outOpt, string.concat(id, "\t", callv(opt, data)));
        }
        assembly {
            mstore(0x40, fmp)
        }
    }
}
