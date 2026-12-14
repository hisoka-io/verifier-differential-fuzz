#!/usr/bin/env bash
# Checks that the replay's verdicts and gas do not depend on the replay's memory history. It replays the calldata of
# a finished run (work/g16/smoke, work/g16/howl_withdraw, work/honk-run) twice more: replay v from a short folder,
# replay w from a longer one with memory grown first by REPLAY_PAD_WORDS. It requires v to match the original run and
# w to match v, byte for byte, in every verdict file. Run it after scripts/reproduce.sh (it needs the generated
# verifiers in */forge/src/gen/).
# usage: scripts/gas-determinism.sh
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
D=$ROOT/work/det
rm -rf "$D"; mkdir -p "$D"
fail=0
same() { # <original file> <replayed file>
  if cmp -s "$1" "$2"; then echo "same  $2"
  else echo "DIFFERS $2 ($(paste "$1" "$2" | awk -F'\t' '$4 != $8' | wc -l) lines)"; fail=1; fi
}
variants=("v 0" "w-from-a-much-longer-folder-name 4096")

for c in smoke:SmokeVerifier howl_withdraw:WithdrawVerifier; do
  C=${c%%:*} NBLS=${c#*:} W=$ROOT/work/g16/${c%%:*}
  [ -f "$W/nbls-sol.tsv" ] || { echo "no finished run in $W; run scripts/reproduce.sh first"; exit 1; }
  NPUB=$(python3 -c "import json,sys;print(json.load(open(sys.argv[1]))['n_public'])" "$ROOT/groth16/fixtures/$C/vk.json")
  SJNAME=Snarkjs$(python3 -c "import sys;print(''.join(p.capitalize() for p in sys.argv[1].split('_')))" "$C")
  for v in "${variants[@]}"; do
    set -- $v; W2=$D/g16-$C-$1; mkdir -p "$W2"; cp "$W/ids" "$W/nbls.cd" "$W/snarkjs.cd" "$W2/"
    (cd "$ROOT/groth16/forge" && REPLAY_PAD_WORDS=$2 G16_DIR="$W2" G16_NBLS="$NBLS.sol:$NBLS" \
      G16_SNARKJS="$SJNAME.sol:$SJNAME" G16_SNARKJS_SIG="verifyProof(uint256[4],uint256[8],uint256[4],uint256[$NPUB])" \
      forge test --match-test test_replay -q)
    for f in nbls-sol.tsv snarkjs-sol.tsv; do same "$W/$f" "$W2/$f"; done
    W=$W2
  done
done

W=$ROOT/work/honk-run
[ -f "$W/std-sol.tsv" ] || { echo "no finished run in $W; run scripts/reproduce.sh first"; exit 1; }
for v in "${variants[@]}"; do
  set -- $v; W2=$D/honk-$1; mkdir -p "$W2"; cp "$W/ids" "$W/honk.cd" "$W2/"
  (cd "$ROOT/honk/forge" && REPLAY_PAD_WORDS=$2 HONK_DIR="$W2" forge test --match-test test_replay -q)
  for f in std-sol.tsv opt-sol.tsv; do same "$W/$f" "$W2/$f"; done
  W=$W2
done

if [ "$fail" = 0 ]; then echo "gas determinism: all 12 comparisons match"; else echo "gas determinism: FAILED"; exit 1; fi
