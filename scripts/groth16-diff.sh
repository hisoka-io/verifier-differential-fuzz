#!/usr/bin/env bash
# Differential run for one Groth16 / BLS12-381 circuit:
#   arkworks (strict EIP-2537 decode) vs the nbls Solidity verifier vs the snarkjs 0.8.0 Solidity verifier (template
#   rendered for the same key) vs the snarkjs 0.8.0 CLI verifier.
# usage: scripts/groth16-diff.sh <fixture name> <nbls contract> <seed> <n_random>
# Needs: cargo, forge with solc 0.8.30, python3, and snarkjs 0.8.0 from scripts/fetch-snarkjs.sh.
# Env: SNARKJS_DIR (the folder given to scripts/fetch-snarkjs.sh),
#      NODE (node binary, >= 18), JOBS (parallel snarkjs CLI processes, default 8),
#      CARGO_TARGET_DIR (default target/ in the repo), ORACLE_MODE (strict, or lenient for the planted-weak oracle).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
C=$1 NBLS=$2 SEED=$3 NRAND=$4
: "${SNARKJS_DIR:?set SNARKJS_DIR to the folder made by scripts/fetch-snarkjs.sh}"
NODE=${NODE:-node} JOBS=${JOBS:-8} ORACLE_MODE=${ORACLE_MODE:-strict}
export CARGO_TARGET_DIR=${CARGO_TARGET_DIR:-$ROOT/target}
W=$ROOT/work/g16/$C
FX=$ROOT/groth16/fixtures/$C
rm -rf "$W"; mkdir -p "$W"
NPUB=$(python3 -c "import json,sys;print(json.load(open(sys.argv[1]))['n_public'])" "$FX/vk.json")
SJNAME=Snarkjs$(python3 -c "import sys;print(''.join(p.capitalize() for p in sys.argv[1].split('_')))" "$C")

echo "== oracle build"; (cd "$ROOT/groth16/oracle" && cargo build --release --offline -q 2>/dev/null || cargo build --release -q)
B=$CARGO_TARGET_DIR/release/g16oracle
echo "== corpus"; "$B" gen "$FX" "$SEED" "$NRAND" > "$W/corpus.tsv"
echo "== arkworks ($ORACLE_MODE)"; "$B" oracle "$FX/vk.json" "$W/corpus.tsv" "$ORACLE_MODE" > "$W/ark.tsv"

echo "== snarkjs key and Solidity verifier"
python3 "$ROOT/groth16/tools/g16.py" vk "$FX/vk.json" "$W/snarkjs-vk.json"
mkdir -p "$ROOT/groth16/forge/src/gen"
"$NODE" "$SNARKJS_DIR/node_modules/ejs/bin/cli.js" "$SNARKJS_DIR/node_modules/snarkjs/templates/verifier_groth16_bls12381.sol.ejs" \
  -f "$W/snarkjs-vk.json" -o "$ROOT/groth16/forge/src/gen/$SJNAME.sol"
sed -i "s/^contract Groth16Verifier/contract $SJNAME/" "$ROOT/groth16/forge/src/gen/$SJNAME.sol"

echo "== Solidity replay (forge)"
python3 "$ROOT/groth16/tools/g16.py" calldata "$W/corpus.tsv" "$NPUB" "$W"
(cd "$ROOT/groth16/forge" && G16_DIR="$W" G16_NBLS="$NBLS.sol:$NBLS" G16_SNARKJS="$SJNAME.sol:$SJNAME" \
  G16_SNARKJS_SIG="verifyProof(uint256[4],uint256[8],uint256[4],uint256[$NPUB])" forge test --match-test test_replay -q)

echo "== snarkjs CLI"
python3 "$ROOT/groth16/tools/g16.py" snarkjs-cases "$W/corpus.tsv" "$NPUB" "$W/sj"
bash "$ROOT/groth16/tools/snarkjs-native.sh" "$SNARKJS_DIR" "$NODE" "$W/snarkjs-vk.json" "$W/sj" "$JOBS" > "$W/snarkjs-cli.tsv"

echo "== compare"
python3 "$ROOT/groth16/tools/g16.py" compare "$W/corpus.tsv" "arkworks=$W/ark.tsv" "nbls-sol=$W/nbls-sol.tsv" \
  "snarkjs-sol=$W/snarkjs-sol.tsv" "snarkjs-cli=$W/snarkjs-cli.tsv" | tee "$W/compare.txt"
python3 "$ROOT/groth16/tools/g16.py" gas "$W/corpus.tsv" "$W/ark.tsv" "nbls-sol=$W/nbls-sol.tsv" \
  "snarkjs-sol=$W/snarkjs-sol.tsv" | tee "$W/gas.txt"
