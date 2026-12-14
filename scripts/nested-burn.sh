#!/usr/bin/env bash
# Measures the rejection cost of a malformed proof when the verifier is called from an application-style contract
# inside a frame with a fixed budget (honk/forge/test/NestedBurn.t.sol). Four verifiers: nbls (smoke) and the snarkjs
# 0.8.0 BLS12-381 verifier (smoke), each with the first off-curve A case of the corpus; bb's default and --optimized
# verifiers, each with the first corpus case that used 29.5M gas or more in the replay. Run it after
# scripts/reproduce.sh. Output: work/burn/burn.tsv (label, mode, budget, case, accepted, gas used by the frame).
# usage: scripts/nested-burn.sh
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
G=$ROOT/work/g16/smoke H=$ROOT/work/honk-run B=$ROOT/work/burn
[ -f "$G/snarkjs-sol.tsv" ] && [ -f "$H/std-sol.tsv" ] || { echo "run scripts/reproduce.sh first"; exit 1; }
rm -rf "$B"; mkdir -p "$B"
line() { sed -n "$(grep -nx "$2" "$1/ids" | cut -d: -f1)p" "$1/$3"; }
cd_() { local l; l=$(line "$1" "$2" "$3"); echo "${l#0x}"; }
code() { python3 -c "import json,sys;print(json.load(open(sys.argv[1]))['bytecode']['object'])" "$1"; }
SELN=$(cast sig "verify(bytes,bytes32[])") SELS=$(cast sig "verifyProof(uint256[4],uint256[8],uint256[4],uint256[2])")
GBAD=$(awk -F'\t' '$3 == "g1-off-curve" {print $1}' "$G/ark.tsv" | while read -r id; do
  [ "$(line "$G" "$id" snarkjs.cd)" != "-" ] && { echo "$id"; break; }; done || true)
[ -n "$GBAD" ] || { echo "no off-curve A case with a snarkjs encoding"; exit 1; }
SBAD=$(awk -F'\t' '$4 >= 29500000 {print $1; exit}' "$H/std-sol.tsv")
OBAD=$(awk -F'\t' '$4 >= 29500000 {print $1; exit}' "$H/opt-sol.tsv")
(cd "$ROOT/groth16/forge" && forge build -q)
{
  printf 'nbls-smoke\tbounded\n'; printf 'snarkjs-smoke\tburns\n'; printf 'bb-default\tburns\n'; printf 'bb-optimized\tburns\n'
} > "$B/jobs"
{
  code "$ROOT/groth16/forge/out/SmokeVerifier.sol/SmokeVerifier.json"
  code "$ROOT/groth16/forge/out/SnarkjsSmoke.sol/SnarkjsSmoke.json"
  echo "artifact:HonkStd.sol:HonkVerifier"; echo "artifact:HonkOpt.sol:HonkVerifier"
} > "$B/code"
{
  echo "$SELN$(cd_ "$G" 0 nbls.cd)"; echo "$SELS$(cd_ "$G" 0 snarkjs.cd)"
  echo "$SELN$(cd_ "$H" 0 honk.cd)"; echo "$SELN$(cd_ "$H" 0 honk.cd)"
} > "$B/valid"
{
  echo "$SELN$(cd_ "$G" "$GBAD" nbls.cd)"; echo "$SELS$(cd_ "$G" "$GBAD" snarkjs.cd)"
  echo "$SELN$(cd_ "$H" "$SBAD" honk.cd)"; echo "$SELN$(cd_ "$H" "$OBAD" honk.cd)"
} > "$B/bad"
echo "bad cases: groth16 smoke id $GBAD ($(awk -F'\t' -v i="$GBAD" '$1 == i {print $2}' "$G/corpus.tsv")), bb default id $SBAD ($(awk -F'\t' -v i="$SBAD" '$1 == i {print $2}' "$H/corpus.tsv")), bb optimized id $OBAD ($(awk -F'\t' -v i="$OBAD" '$1 == i {print $2}' "$H/corpus.tsv"))"
(cd "$ROOT/honk/forge" && BURN_DIR="$B" forge test --match-test test_nested_burn -vv)
column -t "$B/burn.tsv"
