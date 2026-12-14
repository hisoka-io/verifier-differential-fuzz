#!/usr/bin/env bash
# Differential run for UltraHonk (bb 5.3.0, keccak ZK flavor): bb's native `verify -t evm` vs the two Solidity
# verifiers bb writes for the same key (default and --optimized), over a mutation corpus of one proof.
# usage: scripts/honk-diff.sh <seed> <n_random> [regen]
#   regen: rebuild the circuit, proof, key and both verifiers with nargo 1.0.0 and bb 5.3.0 (the committed proof and
#   key are what the headline numbers use). Without it, missing verifiers are written by scripts/honk-verifiers.sh.
# Env: BB (bb 5.3.0 binary, default bb on PATH), NARGO (nargo 1.0.0, only for regen), JOBS (default 8).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SEED=$1 NRAND=$2 REGEN=${3:-}
BB=${BB:-bb} JOBS=${JOBS:-8}
"$BB" --version | grep -qx '5.3.0' || { echo "need bb 5.3.0, got $("$BB" --version)"; exit 1; }
FX=$ROOT/honk/fixtures
if [ "$REGEN" = regen ]; then
  : "${NARGO:?set NARGO to nargo 1.0.0}"
  (cd "$ROOT/honk/circuit" && "$NARGO" execute)
  "$BB" prove -b "$ROOT/honk/circuit/target/sumprod.json" -w "$ROOT/honk/circuit/target/sumprod.gz" -o "$FX" -t evm --write_vk
  mkdir -p "$ROOT/honk/forge/src/gen"
  "$BB" write_solidity_verifier -k "$FX/vk" -o "$ROOT/honk/forge/src/gen/HonkStd.sol" -t evm
  "$BB" write_solidity_verifier -k "$FX/vk" -o "$ROOT/honk/forge/src/gen/HonkOpt.sol" -t evm --optimized
  echo "regenerated: proofs are randomised, so the fixtures, SHA256SUMS and corpus hash change"
elif [ ! -f "$ROOT/honk/forge/src/gen/HonkStd.sol" ] || [ ! -f "$ROOT/honk/forge/src/gen/HonkOpt.sol" ]; then
  BB=$BB bash "$ROOT/scripts/honk-verifiers.sh"
fi
W=$ROOT/work/honk-run
rm -rf "$W"; mkdir -p "$W"
echo "== corpus"; python3 "$ROOT/honk/tools/honk.py" gen "$FX/proof" "$FX/public_inputs" "$SEED" "$NRAND" > "$W/corpus.tsv"
echo "== bb native verify"; python3 "$ROOT/honk/tools/honk.py" native "$BB" "$FX/vk" "$W/corpus.tsv" "$W/cases" "$JOBS" > "$W/native.tsv"
rm -rf "$W/cases"
echo "== Solidity replay (forge)"
python3 "$ROOT/honk/tools/honk.py" calldata "$W/corpus.tsv" "$W"
(cd "$ROOT/honk/forge" && HONK_DIR="$W" forge test --match-test test_replay -q)
echo "== compare"
python3 "$ROOT/groth16/tools/g16.py" compare "$W/corpus.tsv" "bb-native=$W/native.tsv" "honk-sol=$W/std-sol.tsv" \
  "honk-opt-sol=$W/opt-sol.tsv" | tee "$W/compare.txt"
python3 "$ROOT/groth16/tools/g16.py" gas "$W/corpus.tsv" "$W/native.tsv" "honk-sol=$W/std-sol.tsv" \
  "honk-opt-sol=$W/opt-sol.tsv" | tee "$W/gas.txt"
