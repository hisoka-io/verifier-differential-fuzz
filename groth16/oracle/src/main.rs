//! Groth16 / BLS12-381 differential corpus generator and arkworks oracle.
//!
//! `gen <fixture dir> <seed> <n_random>` prints a TSV corpus: id, label, proof hex, public inputs hex (32-byte words).
//! `oracle <vk.json> <corpus.tsv> strict|lenient` prints id, verdict (1 accept, 0 reject), reason.
//!
//! The strict oracle decodes exactly as EIP-2537 specifies (64-byte Fp with 16 zero padding bytes and a value below p,
//! the all-zero encoding for infinity, on-curve and prime-order subgroup checks for every proof point) and requires each
//! public input to be below the scalar order r, then runs ark-groth16's verifier. The lenient oracle is a deliberately
//! weaker decoder (coordinates and inputs reduced modulo the field, no subgroup check) used to show the harness detects
//! a decoder that accepts aliases.

use ark_bls12_381::{g1, g2, Bls12_381, Fq, Fq2, Fr, G1Affine, G1Projective, G2Affine, G2Projective};
use ark_ec::short_weierstrass::SWCurveConfig;
use ark_ec::{AffineRepr, CurveGroup, PrimeGroup};
use ark_ff::{BigInteger, Field, PrimeField, UniformRand, Zero};
use ark_groth16::{Groth16, Proof, VerifyingKey};
use num_bigint::BigUint;
use rand::rngs::StdRng;
use rand::{Rng, SeedableRng};
use std::fmt::Write as _;

fn p_big() -> BigUint {
    BigUint::from_bytes_be(&Fq::MODULUS.to_bytes_be())
}
fn r_big() -> BigUint {
    BigUint::from_bytes_be(&Fr::MODULUS.to_bytes_be())
}
fn be_fixed(v: &BigUint, len: usize) -> Vec<u8> {
    let b = v.to_bytes_be();
    assert!(b.len() <= len, "value does not fit {len} bytes");
    let mut out = vec![0u8; len - b.len()];
    out.extend_from_slice(&b);
    out
}
fn fq_bytes(x: &Fq) -> Vec<u8> {
    be_fixed(&BigUint::from_bytes_be(&x.into_bigint().to_bytes_be()), 64)
}
fn g1_bytes(p: &G1Affine) -> Vec<u8> {
    if p.is_zero() {
        return vec![0u8; 128];
    }
    [fq_bytes(&p.x), fq_bytes(&p.y)].concat()
}
fn g2_bytes(p: &G2Affine) -> Vec<u8> {
    if p.is_zero() {
        return vec![0u8; 256];
    }
    [fq_bytes(&p.x.c0), fq_bytes(&p.x.c1), fq_bytes(&p.y.c0), fq_bytes(&p.y.c1)].concat()
}

#[derive(Clone, Copy, PartialEq)]
enum Mode {
    Strict,
    Lenient,
}

fn dec_fq(b: &[u8], mode: Mode) -> Result<Fq, &'static str> {
    if b.len() != 64 {
        return Err("fp-length");
    }
    match mode {
        Mode::Lenient => Ok(Fq::from_be_bytes_mod_order(b)),
        Mode::Strict => {
            if b[..16].iter().any(|&x| x != 0) {
                return Err("fp-padding");
            }
            let v = BigUint::from_bytes_be(&b[16..]);
            if v >= p_big() {
                return Err("fp-noncanonical");
            }
            Ok(Fq::from_be_bytes_mod_order(&b[16..]))
        }
    }
}

fn dec_g1(b: &[u8], mode: Mode) -> Result<G1Affine, &'static str> {
    if b.iter().all(|&x| x == 0) {
        return Ok(G1Affine::zero());
    }
    let p = G1Affine::new_unchecked(dec_fq(&b[..64], mode)?, dec_fq(&b[64..128], mode)?);
    if !p.is_on_curve() {
        return Err("g1-off-curve");
    }
    if mode == Mode::Strict && !p.is_in_correct_subgroup_assuming_on_curve() {
        return Err("g1-not-subgroup");
    }
    Ok(p)
}

fn dec_g2(b: &[u8], mode: Mode) -> Result<G2Affine, &'static str> {
    if b.iter().all(|&x| x == 0) {
        return Ok(G2Affine::zero());
    }
    let x = Fq2::new(dec_fq(&b[..64], mode)?, dec_fq(&b[64..128], mode)?);
    let y = Fq2::new(dec_fq(&b[128..192], mode)?, dec_fq(&b[192..256], mode)?);
    let p = G2Affine::new_unchecked(x, y);
    if !p.is_on_curve() {
        return Err("g2-off-curve");
    }
    if mode == Mode::Strict && !p.is_in_correct_subgroup_assuming_on_curve() {
        return Err("g2-not-subgroup");
    }
    Ok(p)
}

struct Fixture {
    vk: VerifyingKey<Bls12_381>,
    proof: Vec<u8>,
    pubs: Vec<Vec<u8>>,
}

fn unhex(s: &str) -> Vec<u8> {
    hex::decode(s.trim_start_matches("0x")).expect("hex")
}

fn load_vk(path: &str) -> VerifyingKey<Bls12_381> {
    let v: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(path).expect("read vk")).expect("vk json");
    let s = |k: &str| unhex(v[k].as_str().expect(k));
    let g2n = |k: &str| -dec_g2(&s(k), Mode::Strict).expect(k);
    VerifyingKey {
        alpha_g1: dec_g1(&s("alpha_g1"), Mode::Strict).expect("alpha"),
        beta_g2: g2n("neg_beta_g2"),
        gamma_g2: g2n("neg_gamma_g2"),
        delta_g2: g2n("neg_delta_g2"),
        gamma_abc_g1: v["ic"]
            .as_array()
            .expect("ic")
            .iter()
            .map(|x| dec_g1(&unhex(x.as_str().expect("ic hex")), Mode::Strict).expect("ic point"))
            .collect(),
    }
}

fn load_fixture(dir: &str) -> Fixture {
    let vk = load_vk(&format!("{dir}/vk.json"));
    let p: serde_json::Value =
        serde_json::from_str(&std::fs::read_to_string(format!("{dir}/proof.json")).expect("read proof")).expect("proof json");
    Fixture {
        vk,
        proof: unhex(p["proof"].as_str().expect("proof")),
        pubs: p["public_inputs"].as_array().expect("pubs").iter().map(|x| unhex(x.as_str().expect("pub"))).collect(),
    }
}

/// Returns (accept, reason).
fn oracle(vk: &VerifyingKey<Bls12_381>, proof: &[u8], pubs: &[Vec<u8>], mode: Mode) -> (bool, &'static str) {
    if proof.len() != 512 {
        return (false, "proof-length");
    }
    if pubs.len() + 1 != vk.gamma_abc_g1.len() {
        return (false, "pub-count");
    }
    let mut inputs = Vec::with_capacity(pubs.len());
    for w in pubs {
        if mode == Mode::Strict && BigUint::from_bytes_be(w) >= r_big() {
            return (false, "pub-range");
        }
        inputs.push(Fr::from_be_bytes_mod_order(w));
    }
    let pr = (|| -> Result<Proof<Bls12_381>, &'static str> {
        Ok(Proof { a: dec_g1(&proof[..128], mode)?, b: dec_g2(&proof[128..384], mode)?, c: dec_g1(&proof[384..], mode)? })
    })();
    let pr = match pr {
        Ok(p) => p,
        Err(e) => return (false, e),
    };
    let pvk = ark_groth16::prepare_verifying_key(vk);
    match Groth16::<Bls12_381>::verify_proof(&pvk, &pr, &inputs) {
        Ok(true) => (true, "ok"),
        Ok(false) => (false, "pairing"),
        Err(_) => (false, "verify-error"),
    }
}

fn g1_nonsub(rng: &mut StdRng) -> G1Affine {
    loop {
        let x = Fq::rand(rng);
        let rhs = x * x * x + g1::Config::COEFF_B;
        if let Some(y) = rhs.sqrt() {
            let p = G1Affine::new_unchecked(x, y);
            if p.is_on_curve() && !p.is_in_correct_subgroup_assuming_on_curve() {
                return p;
            }
        }
    }
}
fn g2_nonsub(rng: &mut StdRng) -> G2Affine {
    loop {
        let x = Fq2::rand(rng);
        let rhs = x * x * x + g2::Config::COEFF_B;
        if let Some(y) = rhs.sqrt() {
            let p = G2Affine::new_unchecked(x, y);
            if p.is_on_curve() && !p.is_in_correct_subgroup_assuming_on_curve() {
                return p;
            }
        }
    }
}
/// (0, 2) is on y^2 = x^3 + 4 and has order 3, outside the order-r subgroup.
fn g1_order3() -> G1Affine {
    G1Affine::new_unchecked(Fq::zero(), Fq::from(2u64))
}

struct Gen {
    out: String,
    n: usize,
    base: (Vec<u8>, Vec<Vec<u8>>),
    skipped: usize,
}
impl Gen {
    /// Appends a case; a mutation that leaves the bytes unchanged is counted and skipped.
    fn push(&mut self, label: &str, proof: &[u8], pubs: &[Vec<u8>]) {
        if label != "valid" && proof == self.base.0.as_slice() && pubs == self.base.1.as_slice() {
            self.skipped += 1;
            return;
        }
        let ph: String = pubs.iter().map(hex::encode).collect();
        let pr = if proof.is_empty() { "-".to_string() } else { hex::encode(proof) };
        let ph = if ph.is_empty() { "-".to_string() } else { ph };
        writeln!(self.out, "{}\t{}\t{}\t{}", self.n, label, pr, ph).unwrap();
        self.n += 1;
    }
}

const SLOTS: [&str; 8] = ["A.x", "A.y", "B.x0", "B.x1", "B.y0", "B.y1", "C.x", "C.y"];

fn gen(dir: &str, seed: u64, n_random: usize) -> String {
    let fx = load_fixture(dir);
    let mut rng = StdRng::seed_from_u64(seed);
    let (proof, pubs) = (fx.proof.clone(), fx.pubs.clone());
    let p = p_big();
    let r = r_big();
    let two384 = BigUint::from(1u8) << 384;
    let two512 = BigUint::from(1u8) << 512;
    assert_eq!(oracle(&fx.vk, &proof, &pubs, Mode::Strict), (true, "ok"), "fixture proof must verify");
    let mut g = Gen { out: String::new(), n: 0, base: (proof.clone(), pubs.clone()), skipped: 0 };
    g.push("valid", &proof, &pubs);

    // Fp slot mutations: 8 points' coordinates (16 words of 64 bytes when G2 coordinates are split).
    let slot_names: Vec<String> = SLOTS.iter().map(|s| s.to_string()).collect();
    let offsets = [0usize, 64, 128, 192, 256, 320, 384, 448];
    for (k, off) in offsets.iter().enumerate() {
        let v = BigUint::from_bytes_be(&proof[*off..*off + 64]);
        let kmax = (&two384 - 1u8 - &v) / &p;
        let mut variants: Vec<(String, Vec<u8>)> = vec![
            ("plus-p".into(), be_fixed(&(&v + &p), 64)),
            (format!("plus-{}p", kmax), be_fixed(&(&v + &p * &kmax), 64)),
            ("alias-above-2^384".into(), be_fixed(&(&v + &p * (&kmax + 1u8)), 64)),
            ("eq-p".into(), be_fixed(&p, 64)),
            ("p-minus-1".into(), be_fixed(&(&p - 1u8), 64)),
            ("zero".into(), vec![0u8; 64]),
            ("max-2^384-1".into(), be_fixed(&(&two384 - 1u8), 64)),
            ("max-2^512-1".into(), be_fixed(&(&two512 - 1u8), 64)),
            ("neg".into(), be_fixed(&((&p - &v) % &p), 64)),
            ("plus-1".into(), be_fixed(&((&v + 1u8) % &p), 64)),
        ];
        let mut pad0 = proof[*off..*off + 64].to_vec();
        pad0[0] = 1;
        variants.push(("pad-byte0".into(), pad0));
        let mut pad15 = proof[*off..*off + 64].to_vec();
        pad15[15] = 1;
        variants.push(("pad-byte15".into(), pad15));
        for (name, bytes) in variants {
            let mut m = proof.clone();
            m[*off..*off + 64].copy_from_slice(&bytes);
            g.push(&format!("fp:{}:{}", slot_names[k], name), &m, &pubs);
        }
    }

    // Point-level mutations.
    let a = dec_g1(&proof[..128], Mode::Strict).unwrap();
    let b = dec_g2(&proof[128..384], Mode::Strict).unwrap();
    let c = dec_g1(&proof[384..], Mode::Strict).unwrap();
    let build = |a: &[u8], b: &[u8], c: &[u8]| [a, b, c].concat();
    let (ab, bb, cb) = (g1_bytes(&a), g2_bytes(&b), g1_bytes(&c));
    let g1gen = G1Projective::generator().into_affine();
    let g2gen = G2Projective::generator().into_affine();
    let a_ns = g1_nonsub(&mut rng);
    let c_ns = g1_nonsub(&mut rng);
    let b_ns = g2_nonsub(&mut rng);
    let o3 = g1_order3();
    // A + T with T of order 3: on the curve, outside the subgroup.
    let a_t = (a.into_group() + o3.into_group()).into_affine();
    let c_t = (c.into_group() + o3.into_group()).into_affine();
    let swap_xy = |bytes: &[u8]| [&bytes[64..128], &bytes[..64]].concat();
    let swap_c = |bytes: &[u8]| [&bytes[64..128], &bytes[..64], &bytes[192..256], &bytes[128..192]].concat();
    let swap_g2xy = |bytes: &[u8]| [&bytes[128..256], &bytes[..128]].concat();
    let pts: Vec<(&str, Vec<u8>)> = vec![
        ("pt:A:inf", build(&vec![0; 128], &bb, &cb)),
        ("pt:B:inf", build(&ab, &vec![0; 256], &cb)),
        ("pt:C:inf", build(&ab, &bb, &vec![0; 128])),
        ("pt:all:inf", vec![0u8; 512]),
        ("pt:A:generator", build(&g1_bytes(&g1gen), &bb, &cb)),
        ("pt:B:generator", build(&ab, &g2_bytes(&g2gen), &cb)),
        ("pt:C:generator", build(&ab, &bb, &g1_bytes(&g1gen))),
        ("pt:A:neg", build(&g1_bytes(&-a), &bb, &cb)),
        ("pt:B:neg", build(&ab, &g2_bytes(&-b), &cb)),
        ("pt:C:neg", build(&ab, &bb, &g1_bytes(&-c))),
        ("pt:A:nonsub", build(&g1_bytes(&a_ns), &bb, &cb)),
        ("pt:B:nonsub", build(&ab, &g2_bytes(&b_ns), &cb)),
        ("pt:C:nonsub", build(&ab, &bb, &g1_bytes(&c_ns))),
        ("pt:A:order3", build(&g1_bytes(&o3), &bb, &cb)),
        ("pt:C:order3", build(&ab, &bb, &g1_bytes(&o3))),
        ("pt:A:plus-order3", build(&g1_bytes(&a_t), &bb, &cb)),
        ("pt:C:plus-order3", build(&ab, &bb, &g1_bytes(&c_t))),
        ("pt:A:swap-xy", build(&swap_xy(&ab), &bb, &cb)),
        ("pt:C:swap-xy", build(&ab, &bb, &swap_xy(&cb))),
        ("pt:B:swap-c0c1", build(&ab, &swap_c(&bb), &cb)),
        ("pt:B:swap-xy", build(&ab, &swap_g2xy(&bb), &cb)),
        ("pt:swap-A-C", build(&cb, &bb, &ab)),
        ("pt:A-for-C-only", build(&ab, &bb, &ab)),
        ("pt:negA-negB", build(&g1_bytes(&-a), &g2_bytes(&-b), &cb)),
    ];
    for (l, m) in pts {
        g.push(l, &m, &pubs);
    }
    // Rescaling A by s and B by 1/s keeps e(A, B): a different valid proof of the same statement.
    for _ in 0..2 {
        let s = Fr::rand(&mut rng);
        let a2 = (a * s).into_affine();
        let b2 = (b * s.inverse().unwrap()).into_affine();
        g.push("pt:rescale-A-B", &build(&g1_bytes(&a2), &g2_bytes(&b2), &cb), &pubs);
    }

    // Public input mutations.
    for i in 0..pubs.len() {
        let v = BigUint::from_bytes_be(&pubs[i]);
        let two256 = BigUint::from(1u8) << 256;
        let kmax = (&two256 - 1u8 - &v) / &r;
        let vars: Vec<(String, BigUint)> = vec![
            ("plus-r".into(), &v + &r),
            (format!("plus-{}r", kmax), &v + &r * &kmax),
            ("eq-r".into(), r.clone()),
            ("r-minus-1".into(), &r - 1u8),
            ("max-2^256-1".into(), &two256 - 1u8),
            ("zero".into(), BigUint::from(0u8)),
            ("plus-1".into(), (&v + 1u8) % &r),
        ];
        for (name, nv) in vars {
            let mut pm = pubs.clone();
            pm[i] = be_fixed(&nv, 32);
            g.push(&format!("pub:{}:{}", i, name), &proof, &pm);
        }
    }
    if pubs.len() >= 2 {
        let mut pm = pubs.clone();
        pm.swap(0, 1);
        g.push("pub:swap-0-1", &proof, &pm);
    }
    g.push("len:pubs-minus-1", &proof, &pubs[..pubs.len() - 1]);
    let mut pplus = pubs.clone();
    pplus.push(vec![0u8; 32]);
    g.push("len:pubs-plus-1-zero", &proof, &pplus);
    g.push("len:pubs-none", &proof, &[]);
    for (name, len) in [("len:proof-0", 0usize), ("len:proof-1", 1), ("len:proof-384", 384), ("len:proof-511", 511)] {
        g.push(name, &proof[..len], &pubs);
    }
    for (name, extra) in [("len:proof-513", 1usize), ("len:proof-544", 32), ("len:proof-1024", 512)] {
        let mut m = proof.clone();
        m.extend(std::iter::repeat(0u8).take(extra));
        g.push(name, &m, &pubs);
    }

    // Seeded random mutations: 1 to 3 byte xors anywhere in proof || public inputs, or one random 32-byte word.
    let total = 512 + 32 * pubs.len();
    for _ in 0..n_random {
        let mut buf = proof.clone();
        for w in &pubs {
            buf.extend_from_slice(w);
        }
        let kind = rng.gen_range(0..4);
        let label = if kind < 3 {
            let mut parts = vec![];
            for _ in 0..=kind {
                let pos = rng.gen_range(0..total);
                let x: u8 = rng.gen_range(1..=255);
                buf[pos] ^= x;
                parts.push(format!("{pos}^{x:02x}"));
            }
            format!("rnd:xor:{}", parts.join(","))
        } else {
            let wi = rng.gen_range(0..total / 32);
            let mut w = [0u8; 32];
            rng.fill(&mut w);
            buf[wi * 32..wi * 32 + 32].copy_from_slice(&w);
            format!("rnd:word:{wi}")
        };
        let pm: Vec<Vec<u8>> = buf[512..].chunks(32).map(|c| c.to_vec()).collect();
        g.push(&label, &buf[..512], &pm);
    }
    eprintln!("cases {} (no-op mutations skipped: {})", g.n, g.skipped);
    g.out
}

fn parse_case(line: &str) -> (String, Vec<u8>, Vec<Vec<u8>>) {
    let f: Vec<&str> = line.split('\t').collect();
    let proof = if f[2] == "-" { vec![] } else { unhex(f[2]) };
    let pubs = if f[3] == "-" { vec![] } else { unhex(f[3]).chunks(32).map(|c| c.to_vec()).collect() };
    (f[0].to_string(), proof, pubs)
}

fn main() {
    let a: Vec<String> = std::env::args().collect();
    match a.get(1).map(String::as_str) {
        Some("gen") => {
            print!("{}", gen(&a[2], a[3].parse().expect("seed"), a[4].parse().expect("n_random")));
        }
        Some("oracle") => {
            let vk = load_vk(&a[2]);
            let mode = match a[4].as_str() {
                "strict" => Mode::Strict,
                "lenient" => Mode::Lenient,
                m => panic!("unknown mode {m}"),
            };
            let corpus = std::fs::read_to_string(&a[3]).expect("corpus");
            for line in corpus.lines().filter(|l| !l.is_empty()) {
                let (id, proof, pubs) = parse_case(line);
                let (ok, why) = oracle(&vk, &proof, &pubs, mode);
                println!("{id}\t{}\t{why}", ok as u8);
            }
        }
        _ => {
            eprintln!("usage: g16oracle gen <fixture dir> <seed> <n_random> | oracle <vk.json> <corpus.tsv> strict|lenient");
            std::process::exit(2);
        }
    }
}
