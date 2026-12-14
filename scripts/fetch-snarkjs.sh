#!/usr/bin/env bash
# Installs snarkjs 0.8.0 and its dependencies from the committed lockfile (npm checks every sha512 integrity) into
# <dir>, without running install scripts. snarkjs is GPL-3.0: this repo only calls it as an external program.
# usage: scripts/fetch-snarkjs.sh <dir>
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
D=$1
mkdir -p "$D"
cp "$ROOT/tools/snarkjs/package.json" "$ROOT/tools/snarkjs/package-lock.json" "$D/"
(cd "$D" && npm ci --ignore-scripts --no-audit --no-fund)
grep -q '"version": "0.8.0"' "$D/node_modules/snarkjs/package.json"
echo "snarkjs 0.8.0 installed in $D"
