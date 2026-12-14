#!/usr/bin/env python3
"""Format conversion and comparison for the Groth16 / BLS12-381 differential harness.

  vk <nbls vk.json> <out snarkjs vk.json>        nbls EIP-2537 key -> snarkjs verification_key.json
  calldata <corpus.tsv> <n_public> <out_dir>     ABI argument bytes per case for both Solidity verifiers
  snarkjs-cases <corpus.tsv> <n_public> <dir>    one proof/public JSON pair per case for the snarkjs CLI
  compare <corpus.tsv> <name=verdicts.tsv>...    join verdict files on case id, print agreement and disagreements
  gas <corpus.tsv> <ref verdicts> <name=verdicts.tsv>...  gas per reference reason
"""
import json
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "tools"))
from difftab import abi_bytes_bytes32s, compare, gas_summary, read_corpus  # noqa: E402

P = 0x1A0111EA397FE69A4B1BA7B6434BACD764774B84F38512BF6730D2A0F6B0F6241EABFFFEB153FFFFB9FEFFFFFFFFAAAB
R = 0x73EDA753299D7D483339D80809A1D80553BDA402FFFE5BFEFFFFFFFF00000001


def words64(h):
    return [int(h[i:i + 128], 16) for i in range(0, len(h), 128)]


def g1_obj(b):
    """EIP-2537 G1 bytes -> snarkjs [x, y, z] with the coordinates as given (not reduced)."""
    if int(b, 16) == 0:
        return ["0", "1", "0"]
    x, y = words64(b)
    return [str(x), str(y), "1"]


def g2_obj(b):
    if int(b, 16) == 0:
        return [["0", "0"], ["1", "0"], ["0", "0"]]
    x0, x1, y0, y1 = words64(b)
    return [[str(x0), str(x1)], [str(y0), str(y1)], ["1", "0"]]


def g2_neg_obj(b):
    x0, x1, y0, y1 = words64(b)
    return [[str(x0), str(x1)], [str((P - y0) % P), str((P - y1) % P)], ["1", "0"]]


def cmd_vk(src, dst):
    v = json.load(open(src))
    out = {
        "protocol": "groth16",
        "curve": "bls12381",
        "nPublic": v["n_public"],
        "vk_alpha_1": g1_obj(v["alpha_g1"]),
        "vk_beta_2": g2_neg_obj(v["neg_beta_g2"]),
        "vk_gamma_2": g2_neg_obj(v["neg_gamma_g2"]),
        "vk_delta_2": g2_neg_obj(v["neg_delta_g2"]),
        "IC": [g1_obj(x) for x in v["ic"]],
    }
    json.dump(out, open(dst, "w"), indent=1)


def cmd_calldata(corpus, n_public, out_dir):
    n_public = int(n_public)
    os.makedirs(out_dir, exist_ok=True)
    with open(f"{out_dir}/nbls.cd", "w") as fn, open(f"{out_dir}/snarkjs.cd", "w") as fs, open(f"{out_dir}/ids", "w") as fi:
        for cid, _label, proof, pubs in read_corpus(corpus):
            fi.write(f"{cid}\n")
            fn.write("0x" + abi_bytes_bytes32s(proof, pubs) + "\n")
            # snarkjs takes uint256[4], uint256[8], uint256[4], uint256[n]: fixed sizes, so cases whose
            # proof length or input count differ cannot be expressed through its ABI.
            if len(proof) == 1024 and len(pubs) == n_public:
                fs.write("0x" + proof + "".join(pubs) + "\n")
            else:
                fs.write("-\n")


def cmd_snarkjs_cases(corpus, n_public, out_dir):
    n_public = int(n_public)
    os.makedirs(out_dir, exist_ok=True)
    with open(f"{out_dir}/ids", "w") as fi:
        for cid, _label, proof, pubs in read_corpus(corpus):
            if len(proof) != 1024:
                continue  # not expressible as a snarkjs proof object
            a, b, c = proof[:256], proof[256:768], proof[768:]
            pj = {"pi_a": g1_obj(a), "pi_b": g2_obj(b), "pi_c": g1_obj(c), "protocol": "groth16", "curve": "bls12381"}
            json.dump(pj, open(f"{out_dir}/{cid}.proof.json", "w"))
            json.dump([str(int(w, 16)) for w in pubs], open(f"{out_dir}/{cid}.public.json", "w"))
            fi.write(f"{cid}\n")


if __name__ == "__main__":
    cmds = {"vk": cmd_vk, "calldata": cmd_calldata, "snarkjs-cases": cmd_snarkjs_cases, "compare": compare, "gas": lambda c, ref, *n: gas_summary(c, ref, n)}
    if len(sys.argv) < 2 or sys.argv[1] not in cmds:
        print(__doc__)
        sys.exit(2)
    cmds[sys.argv[1]](*sys.argv[2:])
