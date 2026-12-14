#!/usr/bin/env python3
"""UltraHonk (bb, keccak ZK flavor, BN254) differential corpus and native oracle.

  gen <proof> <public_inputs> <seed> <n_random>     print a corpus (TSV) of mutations of one proof
  native <bb> <vk> <corpus.tsv> <work dir> <jobs>   run `bb verify -t evm` per case, print id, verdict, reason
  calldata <corpus.tsv> <out dir>                   ids and abi.encode(bytes, bytes32[]) per case

The proof layout below follows the generated verifier's loadProof for the ZK flavor (bb 5.3.0): 8 pairing-point limbs,
then G1 commitments (x, y as two 32-byte words) and Fr words.
"""
import os
import random
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "tools"))
from difftab import abi_bytes_bytes32s, read_corpus  # noqa: E402

# BN254 base field (Q) and scalar field (R), named as in the generated verifier.
Q = 21888242871839275222246405745257275088696311157297823662689037894645226208583
R = 21888242871839275222246405745257275088548364400416034343698204186575808495617
NUM_PAIRING_LIMBS = 8
ZK_BATCHED_RELATION_PARTIAL_LENGTH = 9
NUMBER_OF_ENTITIES_ZK = 42
NUM_LIBRA_EVALS = 4


def layout(log_n):
    """List of (name, kind) per 32-byte word; kind is limb-lo, limb-hi, g1x, g1y or fr."""
    words = []
    for i in range(NUM_PAIRING_LIMBS):
        words.append((f"pairing[{i}]", "limb-lo" if i % 2 == 0 else "limb-hi"))

    def g1(name):
        words.append((f"{name}.x", "g1x"))
        words.append((f"{name}.y", "g1y"))

    for n in ["geminiMasking", "w1", "w2", "w3", "lookupReadCounts", "lookupReadTags", "w4", "lookupInverses",
              "zPerm", "libra0"]:
        g1(n)
    words.append(("libraSum", "fr"))
    for i in range(log_n):
        for j in range(ZK_BATCHED_RELATION_PARTIAL_LENGTH):
            words.append((f"sumcheckUni[{i}][{j}]", "fr"))
    for i in range(NUMBER_OF_ENTITIES_ZK):
        words.append((f"sumcheckEval[{i}]", "fr"))
    words.append(("libraEvaluation", "fr"))
    g1("libra1")
    g1("libra2")
    for i in range(log_n - 1):
        g1(f"geminiFold[{i}]")
    for i in range(log_n):
        words.append((f"geminiA[{i}]", "fr"))
    for i in range(NUM_LIBRA_EVALS):
        words.append((f"libraPolyEval[{i}]", "fr"))
    g1("shplonkQ")
    g1("kzgQuotient")
    return words


def log_n_for(nwords):
    for log_n in range(1, 29):
        if len(layout(log_n)) == nwords:
            return log_n
    raise SystemExit(f"no ZK layout has {nwords} words")


def sqrt_q(a):
    s = pow(a, (Q + 1) // 4, Q)  # Q = 3 mod 4
    return s if s * s % Q == a % Q else None


def h32(v):
    return f"{v:064x}"


def gen(proof_path, pubs_path, seed, n_random):
    proof = open(proof_path, "rb").read()
    pubs_b = open(pubs_path, "rb").read()
    rng = random.Random(int(seed))
    words = [proof[i:i + 32].hex() for i in range(0, len(proof), 32)]
    pubs = [pubs_b[i:i + 32].hex() for i in range(0, len(pubs_b), 32)]
    lay = layout(log_n_for(len(words)))
    base = ("".join(words), list(pubs))
    out = []
    skipped = 0

    def push(label, ws, ps):
        nonlocal skipped
        ph, pp = ("".join(ws) if isinstance(ws, list) else ws), list(ps)
        if label != "valid" and (ph, pp) == base:
            skipped += 1
            return
        out.append(f"{len(out)}\t{label}\t{ph or '-'}\t{''.join(pp) or '-'}")

    push("valid", words, pubs)

    def with_word(i, v):
        ws = list(words)
        ws[i] = h32(v)
        return ws

    two256 = 1 << 256
    for i, (name, kind) in enumerate(lay):
        v = int(words[i], 16)
        if kind == "fr":
            k = (two256 - 1 - v) // R
            vs = [("plus-r", v + R), (f"plus-{k}r", v + k * R), ("eq-r", R), ("r-minus-1", R - 1), ("zero", 0),
                  ("max-2^256-1", two256 - 1), ("plus-1", (v + 1) % R)]
        elif kind in ("g1x", "g1y"):
            k = (two256 - 1 - v) // Q
            vs = [("plus-q", v + Q), (f"plus-{k}q", v + k * Q), ("eq-q", Q), ("q-minus-1", Q - 1), ("zero", 0),
                  ("max-2^256-1", two256 - 1), ("plus-1", (v + 1) % Q)]
        else:
            bound = 136 if kind == "limb-lo" else 120
            vs = [("limb-max", (1 << bound) - 1), ("limb-overflow", 1 << bound), ("one", 1),
                  ("max-2^256-1", two256 - 1), ("plus-r", v + R)]
        for lab, nv in vs:
            if nv < two256:
                push(f"word:{name}:{lab}", with_word(i, nv), pubs)

    # Point-level mutations on every commitment: infinity (0,0), negation, generator, another commitment of the
    # proof, coordinates swapped, an off-curve point, and the non-canonical x + q / y + q aliases together.
    g1_idx = [i for i, (_n, kind) in enumerate(lay) if kind == "g1x"]
    for gi, i in enumerate(g1_idx):
        name = lay[i][0][:-2]
        x, y = int(words[i], 16), int(words[i + 1], 16)

        def with_pt(px, py):
            ws = list(words)
            ws[i], ws[i + 1] = h32(px), h32(py)
            return ws

        other = g1_idx[(gi + 1) % len(g1_idx)]
        cases = [("inf", 0, 0), ("neg", x, (Q - y) % Q), ("generator", 1, 2), ("swap-xy", y, x),
                 ("off-curve", x, (y + 1) % Q), ("other-commitment", int(words[other], 16), int(words[other + 1], 16))]
        if x + Q < two256 and y + Q < two256:
            cases.append(("alias-x+q,y+q", x + Q, y + Q))
        for lab, px, py in cases:
            push(f"pt:{name}:{lab}", with_pt(px, py), pubs)

    # Pairing-point object: put the generator into each of the two points (limbs are lo 136 bits, hi rest).
    def limbs(v):
        return [v & ((1 << 136) - 1), v >> 136]

    for p_i in range(2):
        ws = list(words)
        for j, v in enumerate(limbs(1) + limbs(2)):
            ws[p_i * 4 + j] = h32(v)
        push(f"pairing:P{p_i}:generator", ws, pubs)
    ws = list(words)
    for j, v in enumerate(limbs(1) + limbs(2) + limbs(1) + limbs(2)):
        ws[j] = h32(v)
    push("pairing:P0=P1=generator", ws, pubs)

    # Public inputs.
    for i, w in enumerate(pubs):
        v = int(w, 16)
        k = (two256 - 1 - v) // R
        for lab, nv in [("plus-r", v + R), (f"plus-{k}r", v + k * R), ("eq-r", R), ("r-minus-1", R - 1),
                        ("max-2^256-1", two256 - 1), ("plus-1", (v + 1) % R), ("zero", 0)]:
            ps = list(pubs)
            ps[i] = h32(nv)
            push(f"pub:{i}:{lab}", words, ps)
    if len(pubs) >= 2:
        push("pub:swap-0-1", words, [pubs[1], pubs[0]] + pubs[2:])
    push("len:pubs-minus-1", words, pubs[:-1])
    push("len:pubs-plus-1-zero", words, pubs + [h32(0)])
    push("len:pubs-none", words, [])
    full = "".join(words)
    for lab, cut in [("len:proof-0", 0), ("len:proof-1", 1), ("len:proof-minus-1", len(proof) - 1),
                     ("len:proof-minus-32", len(proof) - 32)]:
        push(lab, full[:2 * cut], pubs)
    for lab, extra in [("len:proof-plus-1", 1), ("len:proof-plus-32", 32), ("len:proof-plus-64", 64)]:
        push(lab, full + "00" * extra, pubs)
    push("len:proof-doubled", full + full, pubs)

    # Seeded random mutations over proof || public inputs: 1 to 3 byte xors, or one random 32-byte word.
    blob = bytes.fromhex(full + "".join(pubs))
    plen = len(proof)
    for _ in range(int(n_random)):
        b = bytearray(blob)
        kind = rng.randrange(4)
        if kind < 3:
            parts = []
            for _k in range(kind + 1):
                pos, x = rng.randrange(len(b)), rng.randrange(1, 256)
                b[pos] ^= x
                parts.append(f"{pos}^{x:02x}")
            lab = "rnd:xor:" + ",".join(parts)
        else:
            wi = rng.randrange(len(b) // 32)
            b[wi * 32:wi * 32 + 32] = bytes(rng.randrange(256) for _ in range(32))
            lab = f"rnd:word:{wi}"
        push(lab, b[:plen].hex(), [b[plen:][j:j + 32].hex() for j in range(0, len(b) - plen, 32)])
    sys.stderr.write(f"cases {len(out)} (no-op mutations skipped: {skipped})\n")
    print("\n".join(out))


def native(bb, vk, corpus, work, jobs):
    os.makedirs(work, exist_ok=True)

    def one(case):
        cid, _label, proof, pubs = case
        d = os.path.join(work, str(cid))
        os.makedirs(d, exist_ok=True)
        with open(f"{d}/proof", "wb") as f:
            f.write(bytes.fromhex(proof))
        with open(f"{d}/public_inputs", "wb") as f:
            f.write(bytes.fromhex("".join(pubs)))
        try:
            p = subprocess.run([bb, "verify", "-t", "evm", "-k", vk, "-p", f"{d}/proof", "-i", f"{d}/public_inputs"],
                               capture_output=True, text=True, timeout=120)
        except subprocess.TimeoutExpired:
            return cid, "0", "timeout"
        text = (p.stdout + p.stderr).strip().splitlines()
        last = text[-1] if text else ""
        last = last.split(" (mem:")[0].replace("\t", " ")
        ok = p.returncode == 0 and "verified successfully" in (p.stdout + p.stderr)
        return cid, "1" if ok else "0", f"rc={p.returncode} {last}"[:160]

    with ThreadPoolExecutor(max_workers=int(jobs)) as ex:
        for cid, v, why in ex.map(one, list(read_corpus(corpus))):
            print(f"{cid}\t{v}\t{why}")


def calldata(corpus, out_dir):
    os.makedirs(out_dir, exist_ok=True)
    with open(f"{out_dir}/ids", "w") as fi, open(f"{out_dir}/honk.cd", "w") as fc:
        for cid, _label, proof, pubs in read_corpus(corpus):
            fi.write(f"{cid}\n")
            fc.write("0x" + abi_bytes_bytes32s(proof, pubs) + "\n")


if __name__ == "__main__":
    cmds = {"gen": gen, "native": native, "calldata": calldata}
    if len(sys.argv) < 2 or sys.argv[1] not in cmds:
        print(__doc__)
        sys.exit(2)
    cmds[sys.argv[1]](*sys.argv[2:])
