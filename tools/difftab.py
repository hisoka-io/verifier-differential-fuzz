"""Shared pieces of the differential harnesses: corpus reading, ABI encoding, verdict comparison and gas summary.

A corpus is a TSV file: id, label, proof hex ("-" for empty), public inputs hex as 32-byte words ("-" for none).
A verdict file is a TSV file: id, verdict (1 accept, 0 reject, na not expressible), reason, and optionally gas.
"""
import collections
import statistics


def read_corpus(path):
    for line in open(path):
        line = line.rstrip("\n")
        if not line:
            continue
        cid, label, proof, pubs = line.split("\t")
        proof = "" if proof == "-" else proof
        pubs = "" if pubs == "-" else pubs
        yield int(cid), label, proof, [pubs[i:i + 64] for i in range(0, len(pubs), 64)]


def abi_bytes_bytes32s(proof_hex, pubs):
    """abi.encode(bytes, bytes32[]) without the selector."""
    plen = len(proof_hex) // 2
    padded = proof_hex + "00" * ((32 - plen % 32) % 32)
    off2 = 0x40 + 32 + len(padded) // 2
    return (f"{0x40:064x}{off2:064x}{plen:064x}" + padded + f"{len(pubs):064x}" + "".join(pubs))


def read_verdicts(path):
    out = {}
    for line in open(path):
        f = line.rstrip("\n").split("\t")
        if len(f) >= 2 and f[0].isdigit():
            out[int(f[0])] = (f[1], f[2] if len(f) > 2 else "")
    return out


def compare(corpus, *named):
    names, tables = [], []
    for nv in named:
        n, path = nv.split("=", 1)
        names.append(n)
        tables.append(read_verdicts(path))
    cases = list(read_corpus(corpus))
    agree = {n: [0, 0] for n in names[1:]}  # [agree, comparable]
    accepts = {n: 0 for n in names}
    rows = []
    for cid, label, _p, _q in cases:
        vs = [t.get(cid, ("na", ""))[0] for t in tables]
        for n, v in zip(names, vs):
            if v == "1":
                accepts[n] += 1
        ref = vs[0]
        diff = False
        for n, v in zip(names[1:], vs[1:]):
            if v == "na" or ref == "na":
                continue
            agree[n][1] += 1
            if v == ref:
                agree[n][0] += 1
            else:
                diff = True
        if diff:
            rows.append((cid, label, vs, [t.get(cid, ("", ""))[1] for t in tables]))
    print(f"cases\t{len(cases)}")
    for n in names:
        print(f"accepts\t{n}\t{accepts[n]}")
    for n in names[1:]:
        print(f"agree\t{names[0]}~{n}\t{agree[n][0]} of {agree[n][1]}")
    print(f"disagreements\t{len(rows)}")
    for cid, label, vs, why in rows:
        print("DIFF\t" + str(cid) + "\t" + label + "\t" + "\t".join(f"{n}={v}({w})" for n, v, w in zip(names, vs, why)))


def gas_summary(corpus, ref_path, named):
    """Gas of each Solidity verifier grouped by the reference verifier's reason: count, min, median, max."""
    ref = read_verdicts(ref_path)
    for nv in named:
        n, path = nv.split("=", 1)
        groups = collections.defaultdict(list)
        for line in open(path):
            f = line.rstrip("\n").split("\t")
            if len(f) < 4 or f[1] == "na":
                continue
            groups[ref.get(int(f[0]), ("", "?"))[1]].append(int(f[3]))
        for why, gs in sorted(groups.items()):
            print(f"gas\t{n}\t{why}\tn={len(gs)}\tmin={min(gs)}\tmedian={int(statistics.median(gs))}\tmax={max(gs)}")
