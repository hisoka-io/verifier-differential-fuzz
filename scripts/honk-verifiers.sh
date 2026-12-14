#!/usr/bin/env bash
# Writes both bb 5.3.0 Solidity verifiers (default and --optimized) for honk/fixtures/vk into honk/forge/src/gen/ and
# checks them against honk/fixtures/SHA256SUMS. The generator is deterministic for a key.
# usage: BB=/path/to/bb scripts/honk-verifiers.sh
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
BB=${BB:-bb}
"$BB" --version | grep -qx '5.3.0' || { echo "need bb 5.3.0, got $("$BB" --version)"; exit 1; }
G=$ROOT/honk/forge/src/gen
mkdir -p "$G"
"$BB" write_solidity_verifier -k "$ROOT/honk/fixtures/vk" -o "$G/HonkStd.sol" -t evm > /dev/null
"$BB" write_solidity_verifier -k "$ROOT/honk/fixtures/vk" -o "$G/HonkOpt.sol" -t evm --optimized > /dev/null
(cd "$ROOT/honk" && sha256sum -c --quiet fixtures/SHA256SUMS)
echo "verifiers written and checked: $G"
