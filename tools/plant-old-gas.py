"""Plant for scripts/gas-determinism.sh: puts back the earlier gas reading in a replay test, a Solidity staticcall
whose measured span also covers copying the return data into caller memory (so memory growth from earlier steps
changes the reading). usage: python3 tools/plant-old-gas.py <HonkRun.t.sol or DiffRun.t.sol>"""
import re
import sys

path = sys.argv[1]
src = open(path).read()
pattern = re.compile(
    r"        bool s;\n        uint256 used;\n        bytes memory ret;\n        assembly \{\n"
    r"            let g0 := gas\(\)\n            s := staticcall\(CALL_GAS, v, add\((\w+), 0x20\), mload\(\w+\), 0, 0\)\n"
    r".*?\n        \}\n",
    re.S,
)
match = pattern.search(src)
if not match:
    sys.exit(f"{path}: assembly gas reading not found")
arg = match.group(1)
old = (
    "        uint256 g0 = gasleft();\n"
    f"        (bool s, bytes memory ret) = v.staticcall{{gas: CALL_GAS}}({arg});\n"
    "        uint256 used = g0 - gasleft();\n"
)
open(path, "w").write(src[: match.start()] + old + src[match.end() :])
print(f"planted the earlier gas reading in {path}")
