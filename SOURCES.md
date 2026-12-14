# Sources

Every source this repository uses or learned from. "Used" means code, data or a tool this repository runs; "read"
means ideas only, nothing copied. Links and licences checked 2026-12-13 and 2026-12-14.

## Used

| Source | Licence | Use |
|---|---|---|
| noir-groth16-bls12-381, [hisoka-io/noir-groth16-bls12-381](https://github.com/hisoka-io/noir-groth16-bls12-381) at `acee1e77ba37ffa7e26e27d06a882894ace4e2a6` | MIT OR Apache-2.0 | The nbls Groth16 / BLS12-381 Solidity verifiers [`SmokeVerifier.sol`](https://github.com/hisoka-io/noir-groth16-bls12-381/blob/acee1e77ba37ffa7e26e27d06a882894ace4e2a6/sol/src/SmokeVerifier.sol) and [`WithdrawVerifier.sol`](https://github.com/hisoka-io/noir-groth16-bls12-381/blob/acee1e77ba37ffa7e26e27d06a882894ace4e2a6/sol/src/WithdrawVerifier.sol), their keys and proofs ([`sol/fixtures/smoke`](https://github.com/hisoka-io/noir-groth16-bls12-381/tree/acee1e77ba37ffa7e26e27d06a882894ace4e2a6/sol/fixtures/smoke) and [`sol/fixtures/howl_withdraw`](https://github.com/hisoka-io/noir-groth16-bls12-381/tree/acee1e77ba37ffa7e26e27d06a882894ace4e2a6/sol/fixtures/howl_withdraw), here `groth16/fixtures`), copied byte for byte (hashes in `groth16/fixtures/SHA256SUMS`) |
| Howl circuits, hisoka-io/darkpool at b17ae056 | Apache-2.0 | The withdraw circuit behind the `howl_withdraw` fixture, as ported to BLS12-381 in noir-groth16-bls12-381 |
| arkworks: ark-groth16, ark-bls12-381, ark-ec, ark-ff, ark-serialize 0.6.0 (https://github.com/arkworks-rs) | MIT OR Apache-2.0 | Native Groth16 verifier and curve arithmetic in `groth16/oracle` (dependency) |
| num-bigint, rand 0.8, serde_json, hex (crates.io) | MIT OR Apache-2.0 | Dependencies of `groth16/oracle` |
| barretenberg bb 5.3.0 (https://github.com/AztecProtocol/aztec-packages) | Apache-2.0 | Native UltraHonk prover and verifier (external program); its Solidity verifier generator writes both verifiers under test at run time (`scripts/honk-verifiers.sh`, sha256 in `honk/fixtures/SHA256SUMS`) |
| Noir, nargo 1.0.0 (https://github.com/noir-lang/noir) | MIT OR Apache-2.0 | Compiles and executes `honk/circuit` (external program) |
| snarkjs 0.8.0 by iden3 (https://github.com/iden3/snarkjs, npm `snarkjs@0.8.0`) | GPL-3.0 | External program only: the CLI `groth16 verify`, and `templates/verifier_groth16_bls12381.sol.ejs`, rendered at run time into the ignored `groth16/forge/src/gen/`. Nothing from snarkjs is committed; `tools/snarkjs/package-lock.json` pins it and its dependencies by sha512 |
| ffjavascript 0.4.0 and the other snarkjs dependencies (npm) | GPL-3.0 and others, per package | Installed with snarkjs, run as part of it |
| ejs 3.1.10 (https://github.com/mde/ejs) | Apache-2.0 | Its CLI renders the snarkjs template (external program) |
| Foundry: forge 1.3.2 (https://github.com/foundry-rs/foundry) | MIT OR Apache-2.0 | Runs every Solidity verifier (Prague rules) and the regression suites |
| EIP-2537, precompile for BLS12-381 curve operations (https://eips.ethereum.org/EIPS/eip-2537) | CC0 | Encoding rules the strict oracle implements: 64-byte Fp with 16 zero bytes, all-zero infinity, subgroup checks in MSM and pairing |
| EIP-196 and EIP-197, BN254 precompiles (https://eips.ethereum.org/EIPS/eip-196, /eip-197) | CC0 | Behaviour the bb verifiers rely on for on-curve checks and (0, 0) as identity |

## Read

| Source | Licence | What was learned |
|---|---|---|
| fe-groth16 by Timidan (https://github.com/Timidan/fe-groth16) | Apache-2.0 (one GPL-3.0 circuit) | Differential comparison of two Solidity Groth16 verifiers on BN254 with fixed cases and seeded mutations; its case list (wrong input, x + q, tampered and swapped points, off-curve, all zero, non-canonical coordinates) shaped the grammar here, which adds EIP-2537 padding, subgroup and G2 cases and a native oracle |
| zk-verifier-gauntlet (https://github.com/let-the-dreamers-rise/zk-verifier-gauntlet) | Apache-2.0 | Verifying-key lints and mutation classes for BN254 Groth16 (off-curve, infinity, inputs at or above the modulus, coordinate wraps) |
| barretenberg `sol/test/base/DifferentialFuzzer.sol` and `sol/test/honk/*.t.sol` | Apache-2.0 | Honest-proof differential tests through FFI; the malformed-proof side is what this repository adds |
| snarkjs `src/groth16_verify.js`, `src/proof_validation.js` (0.8.0) | GPL-3.0 | How snarkjs checks reduced coordinates, affine form and subgroup membership before verifying; used to choose the JSON conversion that keeps aliases visible |
| Chaliasos et al., "Towards Fuzzing Zero-Knowledge Proof Circuits" (arXiv 2504.14881) | paper | Taxonomy of ZK fuzzing targets |
| Chaliasos et al., "SoK: What Don't We Know? Understanding Security Vulnerabilities in SNARKs" (USENIX Security 2024, arXiv 2402.15293) | paper | Bug classes on the verifier side of SNARK deployments |
| 0xPARC zk-bug-tracker (https://github.com/0xPARC/zk-bug-tracker) | MIT | Public record of ZK bugs, used for the mutation taxonomy |
| Echidna and Medusa (https://github.com/crytic) | AGPL-3.0 | Considered for coverage-guided fuzzing; not used |
