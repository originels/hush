//! Shamir secret sharing over GF(256): the shared recovery code (FEATURES §1).
//!
//! A share reads `HUSH-<n>-<64 hex digits>-<4 hex checksum>`.

use crate::crypto::{self, random_bytes};
use crate::error::{Error, Result};
use crate::id::{hex, unhex};

fn mul(mut a: u8, mut b: u8) -> u8 {
    let mut p = 0u8;
    while b != 0 {
        if b & 1 != 0 {
            p ^= a;
        }
        let hi = a & 0x80;
        a <<= 1;
        if hi != 0 {
            a ^= 0x1b;
        }
        b >>= 1;
    }
    p
}

fn inv(a: u8) -> u8 {
    // a^254 = a^-1 in GF(256)
    let mut r = 1u8;
    let mut base = a;
    let mut e = 254u8;
    while e != 0 {
        if e & 1 != 0 {
            r = mul(r, base);
        }
        base = mul(base, base);
        e >>= 1;
    }
    r
}

/// Splits a 32-byte secret into `n` shares, any `threshold` of which rebuild it.
pub fn split(secret: &[u8; 32], threshold: u8, n: u8) -> Result<Vec<String>> {
    if threshold < 2 || threshold > n {
        return Err(Error::Invalid("il faut au moins 2 morceaux, et pas plus que le total".into()));
    }
    let mut ys = vec![[0u8; 32]; n as usize];
    for (byte, &s) in secret.iter().enumerate() {
        let mut coeffs = vec![s];
        for _ in 1..threshold {
            coeffs.push(random_bytes::<1>()[0]);
        }
        for x in 1..=n {
            let mut y = 0u8;
            let mut pow = 1u8;
            for &c in &coeffs {
                y ^= mul(c, pow);
                pow = mul(pow, x);
            }
            ys[(x - 1) as usize][byte] = y;
        }
    }
    Ok(ys.iter().enumerate().map(|(i, y)| encode(i as u8 + 1, y)).collect())
}

/// Rebuilds the secret from enough shares.
pub fn combine(shares: &[String]) -> Result<[u8; 32]> {
    let parsed: Vec<(u8, [u8; 32])> = shares.iter().map(|s| decode(s)).collect::<Result<_>>()?;
    if parsed.len() < 2 {
        return Err(Error::Invalid("il faut au moins 2 morceaux du code de secours".into()));
    }
    let mut xs: Vec<u8> = parsed.iter().map(|p| p.0).collect();
    xs.sort_unstable();
    xs.dedup();
    if xs.len() != parsed.len() {
        return Err(Error::Invalid("le même morceau a été donné deux fois".into()));
    }
    let mut secret = [0u8; 32];
    for (i, (xi, yi)) in parsed.iter().enumerate() {
        let mut num = 1u8;
        let mut den = 1u8;
        for (j, (xj, _)) in parsed.iter().enumerate() {
            if i != j {
                num = mul(num, *xj);
                den = mul(den, xj ^ xi);
            }
        }
        let l = mul(num, inv(den));
        for b in 0..32 {
            secret[b] ^= mul(yi[b], l);
        }
    }
    Ok(secret)
}

fn encode(x: u8, y: &[u8; 32]) -> String {
    let body = format!("{x}-{}", hex(y));
    let sum = crypto::sha256(body.as_bytes());
    format!("HUSH-{body}-{}", hex(&sum[..2]))
}

fn decode(s: &str) -> Result<(u8, [u8; 32])> {
    let bad = || Error::Invalid(format!("morceau de code de secours illisible : {s}"));
    let s = s.trim();
    let rest = s.strip_prefix("HUSH-").ok_or_else(bad)?;
    let (body, sum) = rest.rsplit_once('-').ok_or_else(bad)?;
    if hex(&crypto::sha256(body.as_bytes())[..2]) != sum.to_ascii_lowercase() {
        return Err(Error::Invalid(format!("morceau mal recopié : {s}")));
    }
    let (x, y) = body.split_once('-').ok_or_else(bad)?;
    let x: u8 = x.parse().map_err(|_| bad())?;
    let y: [u8; 32] = unhex(y).ok_or_else(bad)?.try_into().map_err(|_| bad())?;
    if x == 0 {
        return Err(bad());
    }
    Ok((x, y))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn any_two_of_three() {
        let secret = random_bytes::<32>();
        let s = split(&secret, 2, 3).unwrap();
        for pair in [[0, 1], [0, 2], [1, 2]] {
            let got = combine(&[s[pair[0]].clone(), s[pair[1]].clone()]).unwrap();
            assert_eq!(got, secret);
        }
        assert!(combine(&[s[0].clone()]).is_err());
        let mut typo = s[0].clone();
        typo.replace_range(10..11, if &typo[10..11] == "a" { "b" } else { "a" });
        assert!(combine(&[typo, s[1].clone()]).is_err());
    }
}
