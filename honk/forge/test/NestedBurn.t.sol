// SPDX-License-Identifier: MIT OR Apache-2.0
pragma solidity ^0.8.25;

interface Vm {
    function envOr(string calldata, string calldata) external view returns (string memory);
    function readLine(string calldata) external view returns (string memory);
    function writeLine(string calldata, string calldata) external;
    function parseBytes(string calldata) external pure returns (bytes memory);
    function toString(uint256) external pure returns (string memory);
    function getCode(string calldata) external view returns (bytes memory);
}

/// Calls a verifier the way an application contract does: a plain call that forwards all the gas it may (63/64).
contract Forwarder {
    function run(address v, bytes calldata cd) external returns (bool accepted) {
        (bool ok, bytes memory ret) = v.call(cd);
        accepted = ok && ret.length == 32 && abi.decode(ret, (uint256)) == 1;
    }
}

/// Measures what a valid proof and a malformed one cost when the verifier sits one call below a frame given a fixed
/// budget (3M, 10M, 30M), as in a transaction that calls an application contract. Any verifier: BURN_DIR holds
/// parallel line files `jobs` (label, then `bounded` or `burns`), `code` (creation code as hex, or `artifact:` and a
/// forge artifact name; it lives in this project because bb's default verifier needs forge's library linking),
/// `valid` and `bad` (full calldata, hex). Output BURN_DIR/burn.tsv: label and mode (the job line), budget, case
/// (valid or bad), accepted, gas used by the frame.
/// Checks: the valid proof is accepted and the malformed one rejected at every budget; `bounded` means the malformed
/// case costs no more than the valid one, `burns` means it uses at least 95% of the budget.
contract NestedBurn {
    Vm internal constant VM = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    function frame(Forwarder f, address v, bytes memory cd, uint256 budget) internal returns (bool acc, uint256 used) {
        bytes memory data = abi.encodeCall(Forwarder.run, (v, cd));
        bool ok;
        assembly {
            mstore(0, 0)
            let g0 := gas()
            ok := call(budget, f, 0, add(data, 0x20), mload(data), 0, 0x20)
            used := sub(g0, gas())
            acc := and(ok, eq(mload(0), 1))
        }
    }

    function test_nested_burn() public {
        string memory dir = VM.envOr("BURN_DIR", string(""));
        if (bytes(dir).length == 0) return; // runs only when inputs are given
        Forwarder f = new Forwarder();
        string memory out = string.concat(dir, "/burn.tsv");
        uint256[3] memory budgets = [uint256(3_000_000), 10_000_000, 30_000_000];
        while (true) {
            string memory job = VM.readLine(string.concat(dir, "/jobs"));
            if (bytes(job).length == 0) break;
            bytes memory code = creationCode(VM.readLine(string.concat(dir, "/code")));
            bytes memory valid = VM.parseBytes(VM.readLine(string.concat(dir, "/valid")));
            bytes memory bad = VM.parseBytes(VM.readLine(string.concat(dir, "/bad")));
            bool burns = endsWith(job, "\tburns");
            address v;
            assembly {
                v := create(0, add(code, 0x20), mload(code))
            }
            require(v != address(0), "deploy failed");
            for (uint256 i = 0; i < 3; i++) {
                check(Case(f, v, job, burns, out), valid, bad, budgets[i]);
            }
        }
    }

    struct Case {
        Forwarder f;
        address v;
        string job;
        bool burns;
        string out;
    }

    function check(Case memory c, bytes memory valid, bytes memory bad, uint256 budget) internal {
        string memory b = VM.toString(budget);
        (bool accV, uint256 gasV) = frame(c.f, c.v, valid, budget);
        (bool accB, uint256 gasB) = frame(c.f, c.v, bad, budget);
        VM.writeLine(c.out, string.concat(c.job, "\t", b, "\tvalid\t", accV ? "1" : "0", "\t", VM.toString(gasV)));
        VM.writeLine(c.out, string.concat(c.job, "\t", b, "\tbad\t", accB ? "1" : "0", "\t", VM.toString(gasB)));
        require(accV, string.concat(c.job, ": valid proof rejected at budget ", b));
        require(!accB, string.concat(c.job, ": malformed proof accepted at budget ", b));
        if (c.burns) {
            require(gasB * 100 >= budget * 95, string.concat(c.job, ": malformed case used under 95% of ", b));
        } else {
            require(gasB <= gasV, string.concat(c.job, ": malformed case cost more than the valid proof at ", b));
        }
    }

    function creationCode(string memory line) internal view returns (bytes memory) {
        bytes memory l = bytes(line);
        if (l.length > 9 && bytes9(l) == bytes9("artifact:")) {
            bytes memory name = new bytes(l.length - 9);
            for (uint256 i = 0; i < name.length; i++) {
                name[i] = l[i + 9];
            }
            return VM.getCode(string(name));
        }
        return VM.parseBytes(line);
    }

    function endsWith(string memory s, string memory suffix) internal pure returns (bool) {
        bytes memory a = bytes(s);
        bytes memory b = bytes(suffix);
        if (b.length > a.length) return false;
        for (uint256 i = 0; i < b.length; i++) {
            if (a[a.length - b.length + i] != b[i]) return false;
        }
        return true;
    }
}
