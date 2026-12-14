# Reproduce

All commands run from the repository root. Expected outputs are the MEASURED values in [RESULTS.md](RESULTS.md).

## Tools

| Tool | Version used | Notes |
|---|---|---|
| forge, cast (Foundry) | 1.3.2 | forge fetches solc 0.8.30; tests run under Prague rules (EIP-2537); `scripts/nested-burn.sh` uses `cast sig` |
| cargo / rustc | 1.98.1 | ark-groth16 0.6.0, ark-bls12-381 0.6.0 (`groth16/oracle/Cargo.lock`), fetched from crates.io when not cached |
| python3 | 3.10 or newer | standard library only |
| Node and npm | 18 or newer (runs here on 25) | for snarkjs |
| snarkjs | 0.8.0 | `scripts/fetch-snarkjs.sh <dir>` installs it from `tools/snarkjs/package-lock.json` |
| bb | 5.3.0 | pass its path as `BB`; the scripts refuse other versions |
| nargo | 1.0.0 | only to regenerate the UltraHonk fixtures |

## Everything

```sh
bash scripts/fetch-snarkjs.sh work/snarkjs
BB=/path/to/bb SNARKJS_DIR=$PWD/work/snarkjs JOBS=8 bash scripts/reproduce.sh
```

About 8 to 12 minutes on 16 cores (565 s and 577 s measured on two fresh clones, 474 s on an independent fresh clone,
736 s for this version with the two gas checks on a loaded machine; all gave identical agreement figures).
`work/SUMMARY.txt` then holds, per circuit, the accept counts, the agreement lines, any `DIFF` line, the gas per
reference reason, and the corpus sha256 (`90578a78...`, `0127796b...`, `c1cc2c22...` for seed 20261214 with 2,000
random cases).

## Single steps

```sh
# Regression suites (the UltraHonk one needs the verifiers written from the committed key)
(cd groth16/forge && forge test --match-contract Regress)
BB=/path/to/bb bash scripts/honk-verifiers.sh
(cd honk/forge && forge test --match-contract HonkRegress)

# Groth16: corpus, arkworks, both Solidity verifiers, snarkjs CLI, comparison
SNARKJS_DIR=$PWD/work/snarkjs bash scripts/groth16-diff.sh smoke SmokeVerifier 20261214 2000
SNARKJS_DIR=$PWD/work/snarkjs bash scripts/groth16-diff.sh howl_withdraw WithdrawVerifier 20261214 2000

# UltraHonk: corpus, bb native, both Solidity verifiers, comparison
BB=/path/to/bb bash scripts/honk-diff.sh 20261214 2000
# Or rebuild circuit, proof, key and both verifiers before the run (changes the fixtures and therefore the corpus hash):
BB=/path/to/bb NARGO=/path/to/nargo bash scripts/honk-diff.sh 20261214 2000 regen

# Gas determinism (replays the finished runs from other folders, after growing memory) and nested-call cost
bash scripts/gas-determinism.sh
bash scripts/nested-burn.sh
```

Outputs land in `work/g16/<circuit>/` and `work/honk-run/`: `corpus.tsv`, one verdict file per verifier (`ark.tsv`,
`nbls-sol.tsv`, `snarkjs-sol.tsv`, `snarkjs-cli.tsv`, `native.tsv`, `std-sol.tsv`, `opt-sol.tsv`), `compare.txt` and
`gas.txt`. Verdict files are TSV: case id, verdict (1, 0, or `na` when the verifier's interface cannot express the
case), reason, and gas for Solidity verifiers.

## Plants (showing the harness can fail)

Each plant edits one file, runs, then restores it; compare `sha256sum` before and after.

```sh
# 1. Weakened native decoder: expect 30 DIFF lines on smoke
ORACLE_MODE=lenient SNARKJS_DIR=$PWD/work/snarkjs bash scripts/groth16-diff.sh smoke SmokeVerifier 20261214 2000

# 2. nbls verifier without its input range check: expect 4 DIFF lines, Regress red at "input 0 plus r accepted"
cp groth16/forge/src/SmokeVerifier.sol work/keep.sol
sed -i 's/if (uint256(publicInputs\[i\]) >= R) return false;/if (false) return false;/' groth16/forge/src/SmokeVerifier.sol
SNARKJS_DIR=$PWD/work/snarkjs bash scripts/groth16-diff.sh smoke SmokeVerifier 20261214 2000
(cd groth16/forge && forge test --match-contract Regress)
cp work/keep.sol groth16/forge/src/SmokeVerifier.sol

# 3. bb verifier without its Shplemini check: expect 261 DIFF lines, HonkRegress red
sed -i 's/^        require(verifyShplemini(p, vk, t), Errors.ShpleminiFailed());$/        \/\/ planted/' honk/forge/src/gen/HonkStd.sol
BB=/path/to/bb bash scripts/honk-diff.sh 20261214 2000
(cd honk/forge && forge test --match-contract HonkRegress)
BB=/path/to/bb bash scripts/honk-verifiers.sh   # rewrites and checks the verifiers

# 4. bb verifier reducing Fr words instead of rejecting them: expect 209 DIFF lines, HonkRegress red
python3 - <<'PY'
p = "honk/forge/src/gen/HonkStd.sol"; s = open(p).read()
s = s.replace("uint256 v = uint256(value);\n            require(v < MODULUS, Errors.ValueGeFieldOrder());",
              "uint256 v = uint256(value) % MODULUS;")
open(p, "w").write(s)
PY
BB=/path/to/bb bash scripts/honk-diff.sh 20261214 2000
(cd honk/forge && forge test --match-contract HonkRegress)
BB=/path/to/bb bash scripts/honk-verifiers.sh   # rewrites and checks the verifiers

# 5. snarkjs Solidity template without its public input range check: expect 4 DIFF lines on smoke
T=work/snarkjs/node_modules/snarkjs/templates/verifier_groth16_bls12381.sol.ejs
cp "$T" work/keep-tpl.ejs; sha256sum "$T"
sed -i 's/^                if iszero(lt(v, r)) {$/                if 0 {/' "$T"
SNARKJS_DIR=$PWD/work/snarkjs bash scripts/groth16-diff.sh smoke SmokeVerifier 20261214 2000
cp work/keep-tpl.ejs "$T"; sha256sum "$T"

# 6. bb --optimized verifier ignoring the pairing result: expect 44 DIFF lines, HonkRegress red
sed -i 's/if iszero(and(pairing_success, mload(0x00))) {/if iszero(pairing_success) {/' honk/forge/src/gen/HonkOpt.sol
BB=/path/to/bb bash scripts/honk-diff.sh 20261214 2000
(cd honk/forge && forge test --match-contract HonkRegress)
BB=/path/to/bb bash scripts/honk-verifiers.sh   # rewrites and checks the verifiers

# 7. snarkjs CLI without its public input range check: expect 4 DIFF lines on smoke
J=work/snarkjs/node_modules/snarkjs/src/groth16_verify.js
cp "$J" work/keep-verify.js; sha256sum "$J"
sed -i 's/return Scalar.geq(value, 0) \&\& Scalar.lt(value, curve.r);/return true;/' "$J"
SNARKJS_DIR=$PWD/work/snarkjs bash scripts/groth16-diff.sh smoke SmokeVerifier 20261214 2000
cp work/keep-verify.js "$J"; sha256sum "$J"

# 8. Replay gas read the old way (Solidity call, caller memory included): gas-determinism.sh fails
cp honk/forge/test/HonkRun.t.sol work/keep-run.sol
python3 tools/plant-old-gas.py honk/forge/test/HonkRun.t.sol
bash scripts/gas-determinism.sh
cp work/keep-run.sol honk/forge/test/HonkRun.t.sol

# 9. snarkjs verifier with each precompile call capped at 200,000 gas: nested-burn.sh fails ("used under 95%")
sed -i 's/staticcall(sub(gas(), 2000), addr/staticcall(200000, addr/' groth16/forge/src/gen/SnarkjsSmoke.sol
bash scripts/nested-burn.sh
SJ=work/snarkjs/node_modules; F=groth16/forge/src/gen/SnarkjsSmoke.sol   # re-render, then compare sha256
node $SJ/ejs/bin/cli.js $SJ/snarkjs/templates/verifier_groth16_bls12381.sol.ejs -f work/g16/smoke/snarkjs-vk.json -o $F
sed -i 's/^contract Groth16Verifier/contract SnarkjsSmoke/' $F
```

Committed file hashes: `groth16/fixtures/SHA256SUMS` (fixtures and nbls verifiers, copied from
[noir-groth16-bls12-381](https://github.com/hisoka-io/noir-groth16-bls12-381/tree/acee1e77ba37ffa7e26e27d06a882894ace4e2a6) at commit acee1e7: `sol/src/` and
`sol/fixtures/{smoke,howl_withdraw}`); `honk/fixtures/SHA256SUMS` (UltraHonk circuit, proof and
key, and the two verifiers bb 5.3.0 writes for that key; `scripts/honk-verifiers.sh` checks them).
