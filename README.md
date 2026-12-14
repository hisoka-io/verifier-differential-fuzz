# verifier-differential-fuzz

Differential fuzzing of generated Solidity proof verifiers against native verifiers, on malformed inputs: field
elements at or above the modulus, non-canonical and padded encodings, off-curve and non-subgroup points, points at
infinity, out-of-range public inputs, and proof and input length edges. One valid proof is mutated into a corpus, and
every verifier of the same statement gets every case.

Headline (MEASURED by `scripts/reproduce.sh` and the plant steps in REPRODUCE.md): over 7,527 cases on 3 circuits,
every verifier agrees with its native verifier on every case its interface can express, and seven planted weaknesses
(in the arkworks reference and in each compared verifier) each produce disagreements. Scope: two Groth16 verifiers
(nbls, snarkjs 0.8.0) and two UltraHonk verifiers (bb 5.3.0 default and `--optimized`), on two small test circuits and
a BLS12-381 port of Howl's withdraw circuit, with one valid proof per circuit mutated by a fixed grammar plus 2,000
seeded random cases.

**Status: experimental.** Two proof stacks are covered: Groth16 on BLS12-381 through the EIP-2537 precompiles, and
UltraHonk (bb 5.3.0, keccak ZK flavor, BN254). Every verifier runs locally with no network access (the Solidity ones
in forge under Prague rules); the network is used only to fetch snarkjs (npm, pinned lockfile), solc (forge), the Rust
crates (cargo, pinned `Cargo.lock`) and, on the first `bb verify` without a local CRS cache (`~/.bb-crs`), bb's CRS
from crs.aztec-labs.com. The next milestones are listed in [RESULTS.md](RESULTS.md) section 7.

## Run it

```sh
bash scripts/fetch-snarkjs.sh work/snarkjs                   # snarkjs 0.8.0 from the committed lockfile
BB=/path/to/bb-5.3.0 SNARKJS_DIR=$PWD/work/snarkjs bash scripts/reproduce.sh
cat work/SUMMARY.txt                                         # agreement, disagreements, gas per reason, corpus sha256
```

Needs Foundry's forge and cast (solc 0.8.30 is fetched by forge), cargo, python3, Node 18 or newer with npm, and bb
5.3.0. A full run takes about 10 minutes on 16 cores. [REPRODUCE.md](REPRODUCE.md) lists the single steps, the plants
and the expected outputs.

## Headline results (MEASURED by `scripts/reproduce.sh`; details and tags in [RESULTS.md](RESULTS.md))

| Stack | Circuit | Verifiers compared on the same cases | Cases | Agreement | Accepted |
|---|---|---|---:|---|---:|
| Groth16 / BLS12-381 | smoke (2 public inputs) | arkworks 0.6 (strict EIP-2537 decode), nbls Solidity, snarkjs 0.8.0 Solidity, snarkjs 0.8.0 CLI | 2,148 | 2,148 of 2,148 / 2,138 of 2,138 / 2,141 of 2,141 | 4 |
| Groth16 / BLS12-381 | Howl withdraw port (18 public inputs) | same four | 2,258 | 2,258 of 2,258 / 2,248 of 2,248 / 2,251 of 2,251 | 4 |
| UltraHonk / BN254 | sumprod (2 public inputs) | bb 5.3.0 `verify -t evm`, bb Solidity verifier, bb `--optimized` Solidity verifier | 3,121 | 3,121 of 3,121 / 3,121 of 3,121 | 1 |

Agreement is counted against the native verifier (arkworks, bb) over the cases each verifier's interface can express.
The accepted Groth16 cases are the fixture proof and three re-encodings that are valid proofs of the same statement
(`(-A, -B)` and two `(sA, B/s)` rescalings), accepted by all four verifiers. Every verifier rejects every encoding
alias, padding byte, off-curve point, non-subgroup point and out-of-range input in the corpora.

Rejection cost differs by an order of magnitude or more. It is a cost property: every verdict is correct, and the gas
is what the caller pays for the rejection (gas used by the verifier call, forge, MEASURED; the reading is checked to
be independent of the replay's history):

| Verifier | Valid proof | Malformed point, typical | Malformed point, worst case in corpus |
|---|---:|---:|---:|
| nbls Groth16, smoke | 193,939 | 193,939 | 193,939 |
| snarkjs 0.8.0 Groth16 BLS12-381, smoke | 193,639 | 9,844,317 | 9,844,317 (the whole 10M call budget) |
| bb 5.3.0 UltraHonk | 1,787,237 | 297,100 | 30,000,132 (the whole 30M call budget) |
| bb 5.3.0 UltraHonk `--optimized` | 503,410 | 46,993 | 30,000,132 (the whole 30M call budget) |

The nbls verifier gives each precompile call its EIP-2537 price as a gas limit, so a malformed point costs the same as
a valid proof. The snarkjs BLS12-381 template forwards all but 2,000 of the remaining gas to each precompile, and a
failing EIP-2537 call consumes what it was given. The bb verifiers reach a failing BN254 precompile when a commitment
absorbed after sumcheck (Shplonk Q, KZG quotient) is off the curve, with the same effect. Called from an
application-style contract, a malformed point uses 96.9% (snarkjs) and 98.4% (bb) of whatever budget the frame has, at
3M, 10M and 30M alike.

The harness is shown able to fail, in every compared column. Planted weaknesses produce disagreements: a weakened
arkworks decoder (30), the nbls verifier without its public input range check (4), the default UltraHonk verifier
without its Shplemini check (261) or reducing proof scalars modulo r instead of rejecting them (209, every one a second
encoding of the valid proof), the snarkjs Solidity template without its input range check (4), the optimized
UltraHonk verifier ignoring the pairing result (44), and the snarkjs CLI without its input range check (4). Two more
plants turn the gas checks red. The nbls and UltraHonk verifier plants also turn the regression suites red; each
plant was restored by sha256.

## Layout

- `groth16/oracle`: Rust corpus generator and arkworks oracle (strict and deliberately lenient decoders).
- `groth16/forge`: the nbls verifiers under test, the corpus replay test and the regression suite `Regress.t.sol`.
- `groth16/tools`: key and proof conversion to snarkjs's JSON, calldata encoding, the snarkjs CLI runner.
- `honk/circuit`, `honk/fixtures`, `honk/forge`: the Noir circuit, its proof and key, the replay test and the
  regression suite `HonkRegress.t.sol`. `scripts/honk-verifiers.sh` writes both bb Solidity verifiers from the
  committed key into `honk/forge/src/gen/` and checks their sha256 (bb's generator is deterministic for a key).
  `honk/tools/honk.py` holds the proof layout, the mutation grammar and the bb CLI runner.
- `honk/forge/test/NestedBurn.t.sol` with `scripts/nested-burn.sh`: cost of a valid and a malformed proof one call
  below a fixed-budget frame, for all four Solidity verifiers.
- `scripts/gas-determinism.sh`: replays finished runs from other folders after growing memory and requires
  identical verdict files; `tools/plant-old-gas.py` is its plant.
- `tools/difftab.py`: shared corpus format, comparison and gas summary.

## Builds on

arkworks (ark-groth16, ark-bls12-381), barretenberg (bb 5.3.0, its Solidity verifier generator), Noir (nargo 1.0.0),
snarkjs 0.8.0 by iden3 (called only as an external program), ejs, Foundry, EIP-2537, EIP-196 and EIP-197. The Groth16
verifiers and fixtures come from [noir-groth16-bls12-381](https://github.com/hisoka-io/noir-groth16-bls12-381/tree/acee1e77ba37ffa7e26e27d06a882894ace4e2a6) at commit acee1e7. The
case list builds on the ideas of fe-groth16 and zk-verifier-gauntlet. Full list with licences in
[SOURCES.md](SOURCES.md) and [NOTICE](NOTICE).

## Licence

MIT OR Apache-2.0 ([LICENSE-MIT](LICENSE-MIT), [LICENSE-APACHE](LICENSE-APACHE)). The bb-generated verifiers
(Apache-2.0) are written at run time, not committed. snarkjs is GPL-3.0 and is not part of this repository: it is
installed at run time and its rendered verifier stays in the ignored `groth16/forge/src/gen/`. See [NOTICE](NOTICE).
