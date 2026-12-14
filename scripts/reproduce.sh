#!/usr/bin/env bash
# Runs everything behind the headline numbers: both regression suites, the Groth16 differential runs on two circuits,
# the UltraHonk differential run, the gas determinism check and the nested-call rejection cost. Summary in
# work/SUMMARY.txt.
# Env: BB (bb 5.3.0), NODE and npm (Node >= 18), SNARKJS_DIR (optional; fetched into work/snarkjs when unset), JOBS.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
SEED=${SEED:-20261214} NRAND=${NRAND:-2000}
if [ -z "${SNARKJS_DIR:-}" ]; then
  SNARKJS_DIR=$ROOT/work/snarkjs
  [ -f "$SNARKJS_DIR/node_modules/snarkjs/package.json" ] || bash scripts/fetch-snarkjs.sh "$SNARKJS_DIR"
fi
export SNARKJS_DIR
echo "== bb verifiers from the committed key"
bash scripts/honk-verifiers.sh
echo "== regression suites"
(cd groth16/forge && forge test --match-contract Regress)
(cd honk/forge && forge test --match-contract HonkRegress)
bash scripts/groth16-diff.sh smoke SmokeVerifier "$SEED" "$NRAND"
bash scripts/groth16-diff.sh howl_withdraw WithdrawVerifier "$SEED" "$NRAND"
bash scripts/honk-diff.sh "$SEED" "$NRAND"
echo "== gas determinism"
bash scripts/gas-determinism.sh | tee work/determinism.txt
echo "== nested-call rejection cost"
bash scripts/nested-burn.sh
{
  for d in work/g16/smoke work/g16/howl_withdraw work/honk-run; do
    echo "## $d"; grep -v '^DIFF' "$d/compare.txt"; grep '^DIFF' "$d/compare.txt" || true; cat "$d/gas.txt"
    echo "corpus sha256 $(sha256sum < "$d/corpus.tsv" | cut -d' ' -f1)"
  done
  echo "## gas determinism"; tail -n 1 work/determinism.txt
  echo "## nested-call rejection cost (label, mode, budget, case, accepted, gas)"; cat work/burn/burn.tsv
} > work/SUMMARY.txt
cat work/SUMMARY.txt
