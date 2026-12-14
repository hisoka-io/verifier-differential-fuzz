# Results

Tags: **MEASURED** (run here; command and output named), **DERIVED** (arithmetic on measured values), **READ** (cited
source), **INFERRED** (reasoning). Every MEASURED row comes from `bash scripts/reproduce.sh` with seed 20261214 and
2,000 random mutations per circuit; its output is `work/SUMMARY.txt` and the per-verifier verdict files under
`work/` (log of the run behind this version: 736 s, rc 0).
Machine: 16 cores, Linux. Tools: forge 1.3.2 (Prague rules, solc 0.8.30), cargo with ark-groth16 0.6.0, bb 5.3.0,
nargo 1.0.0, snarkjs 0.8.0, Node 25.

## 1. What is compared

For one valid proof per circuit the corpus generator writes a list of cases (proof bytes, public inputs). Every
verifier of the same statement judges every case it can express; a case is accepted only when the verifier says so
exactly (Solidity: a successful call returning 32 bytes equal to 1; CLI: exit code 0 and its success message).

| Stack | Reference (native) | Compared verifiers |
|---|---|---|
| Groth16 / BLS12-381 | arkworks: ark-groth16 0.6.0 `verify_proof` after a strict EIP-2537 decode (64-byte Fp with 16 zero padding bytes and a value below p, the all-zero encoding for infinity, on-curve and order-r subgroup checks for A, B and C, each public input below r) | nbls Solidity verifier (`verify(bytes,bytes32[])`); snarkjs 0.8.0 `verifier_groth16_bls12381.sol.ejs` rendered for the same key (`verifyProof(uint256[4],uint256[8],uint256[4],uint256[n])`); snarkjs 0.8.0 CLI `groth16 verify` |
| UltraHonk / BN254 | bb 5.3.0 `verify -t evm` | bb 5.3.0 `write_solidity_verifier -t evm`, and the same with `--optimized` |

The Groth16 key and proof are converted to snarkjs's JSON without reducing anything: each 64-byte EIP-2537 coordinate
becomes the integer it encodes, so an alias above p stays above p. snarkjs's fixed-size ABI cannot express a proof
that is not 512 bytes or a different number of inputs, and its CLI cannot express a proof of another length; those
cases are counted as not applicable for that verifier, which is why its denominators are smaller.

## 2. Corpora (MEASURED)

| Circuit | Structured cases | Random cases | Total | Corpus sha256 |
|---|---:|---:|---:|---|
| Groth16 smoke | 148 | 2,000 | 2,148 | 90578a78bee19e9d68fcde5d21c707c31c88f5c780714ebe68a66707a7e36773 |
| Groth16 Howl withdraw port | 258 | 2,000 | 2,258 | 0127796b690631953f6d0c5d24cd5fd0a6817ab116355ee923a32d035768e387 |
| UltraHonk sumprod | 1,121 | 2,000 | 3,121 | c1cc2c22aedda316060079bdefce39967f014a052eccf45e9aad680d74dce8b6 |

The corpus is deterministic for a seed: the smoke corpus hash was the same in every run, four of them in an
independent re-run on a fresh clone, and the UltraHonk corpus hash in six there (MEASURED).

Structured Groth16 cases: for each of the 8 Fp slots (A.x, A.y, B.x0, B.x1, B.y0, B.y1, C.x, C.y): v + p, v + kp for
the largest k below 2^384, the smallest alias at or above 2^384, p, p - 1, 0, 2^384 - 1, 2^512 - 1, p - v, v + 1, a
nonzero padding byte 0 and byte 15. Per point: infinity, generator, negation, a random on-curve point outside the
subgroup, the order-3 point (0, 2), the point plus (0, 2), x and y swapped, c0 and c1 swapped in G2, A and C swapped,
(-A, -B), two (sA, B/s) rescalings. Per public input: v + r, v + kr, r, r - 1, 2^256 - 1, 0, v + 1; inputs swapped;
one input fewer, one more, none; proof lengths 0, 1, 384, 511, 513, 544 and 1,024 bytes. Mutations that leave the bytes
unchanged are skipped and counted.

Structured UltraHonk cases (layout of the ZK flavor's `loadProof`, log n = 5, 142 words): every Fr word gets
v + r, v + kr, r, r - 1, 0, 2^256 - 1, v + 1; every G1 coordinate the same with q; the 8 pairing-point limbs get
their limb maximum, the smallest value over it, 1, 2^256 - 1 and v + r. Every one of the 18 commitments gets (0, 0),
negation, the generator, another commitment of the proof, x and y swapped, an off-curve point, and the x + q, y + q
alias. The pairing-point object gets the generator in either point and in both. Public inputs and lengths as for
Groth16, plus the proof doubled.

Random cases: 1 to 3 byte xors anywhere in proof and public inputs, or one random 32-byte word.

## 3. Agreement (MEASURED)

| Circuit | Pair | Agree | Disagreements |
|---|---|---|---:|
| smoke | arkworks ~ nbls Solidity | 2,148 of 2,148 | 0 |
| smoke | arkworks ~ snarkjs Solidity | 2,138 of 2,138 | 0 |
| smoke | arkworks ~ snarkjs CLI | 2,141 of 2,141 | 0 |
| Howl withdraw port | arkworks ~ nbls Solidity | 2,258 of 2,258 | 0 |
| Howl withdraw port | arkworks ~ snarkjs Solidity | 2,248 of 2,248 | 0 |
| Howl withdraw port | arkworks ~ snarkjs CLI | 2,251 of 2,251 | 0 |
| sumprod | bb native ~ bb Solidity | 3,121 of 3,121 | 0 |
| sumprod | bb native ~ bb Solidity `--optimized` | 3,121 of 3,121 | 0 |

Accepted cases: 4 per Groth16 circuit for every verifier (the proof, (-A, -B), two rescalings), 1 for UltraHonk (the
proof). Each accepted re-encoding is a valid Groth16 proof of the same statement (INFERRED from e(-A, -B) = e(A, B)
and e(sA, B/s) = e(A, B)); no verifier accepted an encoding alias of a field element or point.

Reference reasons on smoke (arkworks, MEASURED): padding 722, off-curve G1 598, off-curve G2 581, wrong pairing 102,
public input at or above r 65, non-canonical Fp 59, G1 outside the subgroup 6, G2 outside the subgroup 1, proof
length 7, input count 3, accepted 4. snarkjs CLI on the same corpus: "Proof commitments are not valid" 1,967,
"Invalid proof" 102, "Public inputs are not valid" 68, OK 4.

Reference reasons on sumprod (bb, MEASURED): "Proof verification failed" 1,267, "Non-canonical proof element" 1,106,
"Deserialized point is not on the curve" 720, "Non-canonical public input" 15, length and count messages 11 (5 proof
size, 3 not a multiple of 32 bytes, 3 `num_public_inputs mismatch`), "Cannot aggregate: incoming pairing points are at
infinity" 1 (KZG quotient set to (0, 0)), verified 1.

Both bb Solidity verifiers end every rejection with the same revert reason per case (MEASURED, 3,120 of 3,120 rejects):
SumcheckFailed 1,680, ValueGeFieldOrder 747, ValueGeGroupOrder 295, ConsistencyCheckFailed 184, ValueGeLimbMax 126,
ShpleminiFailed 61, empty revert data from a failing precompile 16, ProofLengthWrongWithLogN 8,
PublicInputsLengthWrong 3.

## 4. Rejection gas (MEASURED)

Gas is what the verifier call used: the replay test reads `gas()` immediately before and after a bare assembly
`staticcall` with no output area and its input already in memory (10M gas per call for Groth16, 30M for UltraHonk), so
the figure is the callee's execution plus the call itself. It excludes the transaction base cost and calldata.

The readings do not depend on what the replay did before (MEASURED, `scripts/gas-determinism.sh`, part of
`reproduce.sh`): replaying every corpus again from a folder with a longer path and with 4,096 words of memory grown
first gives byte-identical verdict files, 12 of 12. An earlier reading (Solidity `staticcall` between two `gasleft()`
calls) also counted copying the return data into the caller's memory, whose cost depends on how far memory had
already grown; under it the valid UltraHonk proof read 1,790,219 or 1,787,980 (default) and 504,431 or 504,153
(optimized) depending on the folder and memory state (plant 8, section 5). The new reading is 674 to 758 gas below
the earlier one on every UltraHonk case (743 on 3,093 of 3,121) and gives identical verdicts.

| Verifier | Valid proof | Off-curve or alias point (median) | Worst case in corpus | Public input at or above the modulus |
|---|---:|---:|---:|---:|
| nbls, smoke | 193,939 | 193,939 | 193,939 | 907 to 1,026 |
| snarkjs Solidity, smoke | 193,639 | 9,844,317 | 9,844,317 | 682 to 743 |
| nbls, Howl withdraw port | 320,229 | 320,229 | 320,229 | 907 to 2,930 |
| snarkjs Solidity, Howl withdraw port | 317,962 | 9,846,259 | 9,846,259 | 682 to 1,719 |
| bb Solidity, sumprod | 1,787,237 | 297,100 | 30,000,132 | 192,467 to 192,880 |
| bb Solidity `--optimized`, sumprod | 503,410 | 46,993 | 30,000,132 | 19,258 |

- nbls: every malformed point costs exactly what a valid proof costs, because each EIP-2537 call is capped at its price
  (READ: the generated verifier's `staticcall(22776, 0x0c, ...)`, `staticcall(375, 0x0b, ...)` and
  `staticcall(168100, 0x0f, ...)` for smoke).
- snarkjs 0.8.0 BLS12-381 template: forwards `gas() - 2000` to every precompile (READ: `callPrecompile` in
  `verifier_groth16_bls12381.sol.ejs`); a failing EIP-2537 call consumes it all, so every malformed point uses
  the whole budget of the call (9,844,317 of 10,000,000). This is a cost property of the template: the verdict is
  correct, and the caller pays for the rejection.
- bb 5.3.0: 32 of 3,121 cases on the default verifier and 33 on the optimized one used 29.5M or more of the 30M given
  (DERIVED from the verdict files), each touching words 138 to 141 (Shplonk Q or the KZG quotient), which enter the
  transcript after sumcheck and reach the BN254 precompiles in the final MSM and pairing. The 112 point mutations of
  the other 16 commitments fail earlier and cost 29,898 to 1,356,916 (default) or 6,052 to 93,401 (optimized). The same
  cost property as for snarkjs: correct verdict, the caller pays.
- The default bb verifier calls two linked libraries; its valid-proof figure is from the first call of the replay, so
  it includes their first access in the transaction (2,500 gas each above a warm access under EIP-2929). The nested
  test below reads 1,789,223 on that first call and 1,784,223 on later ones (MEASURED), as a transaction that calls
  it once would pay the first.

Nested-call cost (MEASURED, `scripts/nested-burn.sh`, test `honk/forge/test/NestedBurn.t.sol`): each verifier is
called by a small forwarding contract the way an application contract calls it (a plain call that passes on all the
gas it may), inside a frame given a fixed budget. The figure is the gas the frame used. Malformed cases: smoke case 5
(A.x = p - 1, off the curve) for Groth16, case 941 (Shplonk Q x = q - 1) for both bb verifiers.

| Verifier | Valid proof | Malformed, 3M budget | Malformed, 10M | Malformed, 30M |
|---|---:|---:|---:|---:|
| nbls, smoke | 195,124 | 195,124 | 195,124 | 195,124 |
| snarkjs Solidity, smoke | 194,800 | 2,907,942 (96.93%) | 9,690,901 (96.91%) | 29,070,784 (96.90%) |
| bb Solidity, sumprod | 1,789,223 first call, 1,784,223 after | 2,953,456 (98.45%) | 9,844,081 (98.44%) | 29,531,581 (98.44%) |
| bb Solidity `--optimized`, sumprod | 505,396 | 2,953,456 (98.45%) | 9,844,081 (98.44%) | 29,531,581 (98.44%) |

So in a transaction a malformed point costs these verifiers almost all the gas the transaction brings: about
(63/64)^2 = 96.9% of the frame for snarkjs and 63/64 = 98.4% for bb (DERIVED from the table; each call level that
keeps 1/64 back returns it unused, INFERRED). The test asserts the shape: nbls's malformed case costs no more than the
valid proof, and the other three use at least 95% of every budget; both verdicts are checked at every budget.

## 5. The harness can fail (MEASURED)

| Plant | Where | Effect | Log |
|---|---|---|---|
| 1. Lenient arkworks decode (coordinates and inputs reduced mod the field, no subgroup check) | `ORACLE_MODE=lenient` | 30 disagreements on smoke: 24 Fp aliases (3 per slot), A and C plus the order-3 point, 4 public input aliases | `g16-plant-lenient-oracle` |
| 2. nbls verifier without its `>= R` input check | `groth16/forge/src/SmokeVerifier.sol` | 4 disagreements (v + r, v + 2r on each input); `Regress.t.sol` red at "input 0 plus r accepted" | `g16-plant-sol-range`, `g16-regress-plant` |
| 3. bb default verifier without `require(verifyShplemini(...))` | `honk/forge/src/gen/HonkStd.sol` | 261 disagreements (mutations of commitments and evaluations used only by the opening check); `HonkRegress.t.sol` red at "commitment at word 117 infinity" | `honk-plant-no-shplemini`, `honk-regress-plant` |
| 4. bb default verifier reducing Fr words mod r instead of rejecting them | `honk/forge/src/gen/HonkStd.sol` | 209 disagreements, all Fr aliases (below); `HonkRegress.t.sol` red at "word 28 plus modulus accepted" | `honk-plant-fr-range`, `honk-regress-plant-fr` |
| 5. snarkjs Solidity template without `checkField` (public input range) | `verifier_groth16_bls12381.sol.ejs` in the local install | 4 disagreements on smoke (v + r, v + 2r on each input, snarkjs-sol accepts) | `plant5-snarkjs-tpl` |
| 6. bb `--optimized` verifier ignoring the pairing result (`if iszero(pairing_success)`) | `honk/forge/src/gen/HonkOpt.sol` | 44 disagreements; `HonkRegress.t.sol` red at "commitment at word 138 infinity accepted by verifier 1" | `plant6-opt-pairing` |
| 7. snarkjs CLI without its public input range check (`checkValueBelongToField` returns true) | `src/groth16_verify.js` in the local install | 4 disagreements on smoke (v + r, v + 2r on each input, snarkjs-cli prints OK!) | `plant7-snarkjs-cli` |
| 8. Replay gas read the earlier way (Solidity call, return data copy included) | `honk/forge/test/HonkRun.t.sol` via `tools/plant-old-gas.py` | `gas-determinism.sh` red: the longer-path, grown-memory replay differs from the first on 2 default and 6 optimized cases, case 0 among them (1,790,219 vs 1,787,980; 504,431 vs 504,153) | `plant8-old-gas` |
| 9. snarkjs verifier with each precompile call capped at 200,000 gas | `groth16/forge/src/gen/SnarkjsSmoke.sol` | `NestedBurn.t.sol` red at "snarkjs-smoke burns: malformed case used under 95% of 3000000" | `plant9-bounded-snarkjs` |

Every compared column has now been shown able to fail: arkworks (plant 1), nbls Solidity (2), bb default Solidity
(3, 4), snarkjs Solidity (5), bb optimized Solidity (6) and snarkjs CLI (7); the two gas checks by plants 8 and 9.
Every planted file was restored and checked by sha256 (SmokeVerifier.sol d03d26fa...c29, HonkStd.sol 7d5cf52f...167,
HonkOpt.sol 0736ed1a...aaab, the template e3c2c6cb...3ad, groth16_verify.js 6df38d0c...7dc, HonkRun.t.sol
51a63534...521, SnarkjsSmoke.sol f2192d40...371), and the suites were green again.

One observation from the lenient plant (MEASURED): with the subgroup check removed, the pairing equation also holds
for A + T with T = (0, 2), a point of order 3, because the pairing of a point of order coprime to r with a G2 subgroup
point is 1 (INFERRED). The G1 subgroup check rejects such aliases; the EIP-2537 pairing precompile performs it, and
both Solidity verifiers rely on that.

The Fr range check in the bb verifier is load-bearing (MEASURED, log `honk-plant-fr-range`): with
`FrLib.fromBytes32` planted to reduce a word modulo r instead of rejecting it, the default verifier accepts 209
corpus cases that bb native rejects, every one an Fr word replaced by an alias (v + r, v + kr, or r for a zero word)
in the sumcheck univariates and evaluations, Gemini evaluations, Libra values and Libra polynomial evaluations. The
transcript absorbs the reduced values, so an alias yields the same challenges and a second encoding of the proof
verifies. Both shipped bb verifiers keep the check and reject all 209 of these cases.

## 6. Regression suites (MEASURED)

`forge test` in `groth16/forge` and `honk/forge` (part of `scripts/reproduce.sh`):

- `Regress.t.sol`, per fixture (smoke, Howl withdraw port): the proof and (-A, -B) are accepted; for every Fp slot
  v + p, p, padding byte 0, padding byte 15 and all ones are rejected; infinity for A, B, C; negation, the order-3
  point and swapped coordinates for A and C; each input at v + r, r and v + 1; one input fewer and more; 513 and 511
  byte proofs. 2 of 2 pass.
- `HonkRegress.t.sol`, on both bb verifiers: the proof is accepted; every one of the 142 words at its alias (v + modulus
  when it fits, the modulus, all ones; limb overflow for the pairing limbs) is rejected; every one of the 18
  commitments at infinity, negated, off curve and swapped is rejected; public inputs at v + r, r, v + 1; input count
  and proof length edges. 4 of 4 pass.

## 7. Scope and next milestones

- Covered: 2 Groth16 verifiers (nbls, snarkjs 0.8.0) and 2 UltraHonk verifiers (bb 5.3.0 default and optimized)
  against their native verifiers, on 3 circuits. The Groth16 corpus has 6 G1 and 1 G2 structured non-subgroup cases;
  random mutations almost always leave the curve.
- Next milestones: gnark's exported verifiers, a Solidity WHIR verifier, the snarkjs PLONK and FFLONK BLS12-381
  templates, a Howl-sized UltraHonk circuit, coverage-guided mutation (forge invariant fuzzing over the same grammar),
  and a minimiser for random disagreements. Structured cases already change one field each, so each disagreement found
  so far is minimal at field granularity.
