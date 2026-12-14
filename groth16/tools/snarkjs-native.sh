#!/usr/bin/env bash
# Runs `snarkjs groth16 verify` (the snarkjs CLI, an external program) once per case.
# usage: snarkjs-native.sh <snarkjs dir> <node> <snarkjs vk.json> <cases dir> <jobs> > verdicts.tsv
# Output: id, verdict (1 when the CLI exits 0 and prints OK!, else 0), the CLI's last message.
set -euo pipefail
SJ=$1 NODE=$2 VK=$3 DIR=$4 JOBS=$5
one() {
  local id=$1 out rc=0
  out=$(NO_COLOR=1 "$NODE" "$SJ/node_modules/snarkjs/cli.js" groth16 verify "$VK" "$DIR/$id.public.json" "$DIR/$id.proof.json" 2>&1) || rc=$?
  out=$(printf '%s' "$out" | sed 's/\x1b\[[0-9;]*m//g' | tail -n1 | sed 's/.*snarkJS: //')
  if [ "$rc" = 0 ] && [ "$out" = "OK!" ]; then printf '%s\t1\t%s\n' "$id" "$out"; else printf '%s\t0\t%s rc=%s\n' "$id" "$out" "$rc"; fi
}
export -f one; export SJ NODE VK DIR
xargs -P "$JOBS" -I{} bash -c 'one {}' < "$DIR/ids" | sort -n
