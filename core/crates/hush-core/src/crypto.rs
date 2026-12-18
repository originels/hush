//! Keys and primitives: Argon2id, XChaCha20-Poly1305, HKDF, keyed object ids (FORMAT.md §2).

use argon2::{Algorithm, Argon2, Params, Version};
use chacha20poly1305::aead::{Aead, KeyInit, Payload};
use chacha20poly1305::{XChaCha20Poly1305, XNonce};
use hkdf::Hkdf;
use hmac::{Hmac, Mac};
use rand::RngCore;
use sha2::{Digest, Sha256};
use zeroize::Zeroizing;

use crate::error::{Error, Result};
use crate::id::Id;

/// A 32-byte secret, wiped from memory when dropped.
pub type Key = Zeroizing<[u8; 32]>;

pub fn random_bytes<const N: usize>() -> [u8; N] {
    let mut b = [0u8; N];
    rand::rngs::OsRng.fill_bytes(&mut b);
    b
}

pub fn random_key() -> Key {
    Zeroizing::new(random_bytes::<32>())
}

pub fn sha256(data: &[u8]) -> [u8; 32] {
    Sha256::digest(data).into()
}

/// Argon2id cost. Every guess at a password costs an attacker this much memory and time.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct KdfParams {
    pub mem_kib: u32,
    pub passes: u32,
    pub lanes: u32,
}

impl Default for KdfParams {
    /// 256 MiB, 3 passes, 4 lanes.
    fn default() -> Self {
        Self { mem_kib: 256 * 1024, passes: 3, lanes: 4 }
    }
}

impl KdfParams {
    /// 1 GiB, 4 passes: the « paranoïaque » level.
    pub fn paranoid() -> Self {
        Self { mem_kib: 1024 * 1024, passes: 4, lanes: 4 }
    }

    /// For tests only: fast and weak.
    pub fn insecure_fast() -> Self {
        Self { mem_kib: 64, passes: 1, lanes: 1 }
    }

    /// Bounds accepted when opening, so that a crafted header cannot freeze the machine.
    pub fn validate(&self) -> Result<()> {
        let ok = (8..=4 * 1024 * 1024).contains(&self.mem_kib)
            && (1..=64).contains(&self.passes)
            && (1..=64).contains(&self.lanes)
            && self.mem_kib >= 8 * self.lanes;
        if ok { Ok(()) } else { Err(Error::Corrupt("paramètres de dérivation hors limites".into())) }
    }
}

/// What opens a vault: a password, and optionally a key file and a hardware key's response.
pub struct Credentials {
    pub password: Zeroizing<String>,
    pub keyfile: Option<Zeroizing<Vec<u8>>>,
    /// The HMAC response of a YubiKey / FIDO2 hmac-secret to the header's salt.
    pub hardware: Option<Zeroizing<Vec<u8>>>,
}

impl Credentials {
    pub fn password(p: impl Into<String>) -> Self {
        Self { password: Zeroizing::new(p.into()), keyfile: None, hardware: None }
    }

    pub fn with_keyfile(mut self, bytes: Vec<u8>) -> Self {
        self.keyfile = Some(Zeroizing::new(bytes));
        self
    }

    pub fn with_hardware(mut self, response: Vec<u8>) -> Self {
        self.hardware = Some(Zeroizing::new(response));
        self
    }

    pub(crate) fn flags(&self) -> u16 {
        let mut f = 0;
        if self.keyfile.is_some() { f |= crate::header::flags::KEYFILE; }
        if self.hardware.is_some() { f |= crate::header::flags::HARDWARE; }
        f
    }

    fn composite(&self) -> Zeroizing<Vec<u8>> {
        let mut v = Zeroizing::new(Vec::with_capacity(96));
        v.extend_from_slice(&Sha256::digest(self.password.as_bytes()));
        if let Some(k) = &self.keyfile { v.extend_from_slice(&Sha256::digest(k.as_slice())); }
        if let Some(h) = &self.hardware { v.extend_from_slice(&Sha256::digest(h.as_slice())); }
        v
    }
}

/// Password (+ factors) → KEK.
pub fn derive_kek(c: &Credentials, p: KdfParams, salt: &[u8; 32]) -> Result<Key> {
    p.validate()?;
    let params = Params::new(p.mem_kib, p.passes, p.lanes, Some(32))
        .map_err(|e| Error::Invalid(format!("argon2 : {e}")))?;
    let argon = Argon2::new(Algorithm::Argon2id, Version::V0x13, params);
    let mut out = Zeroizing::new([0u8; 32]);
    argon
        .hash_password_into(&c.composite(), salt, out.as_mut())
        .map_err(|e| Error::Invalid(format!("argon2 : {e}")))?;
    Ok(out)
}

pub fn seal(key: &[u8; 32], aad: &[u8], plain: &[u8]) -> ([u8; 24], Vec<u8>) {
    let nonce = random_bytes::<24>();
    let cipher = XChaCha20Poly1305::new(chacha20poly1305::Key::from_slice(key));
    let ct = cipher
        .encrypt(XNonce::from_slice(&nonce), Payload { msg: plain, aad })
        .expect("XChaCha20-Poly1305 encryption cannot fail");
    (nonce, ct)
}

pub fn open(key: &[u8; 32], nonce: &[u8; 24], aad: &[u8], ct: &[u8]) -> Option<Vec<u8>> {
    let cipher = XChaCha20Poly1305::new(chacha20poly1305::Key::from_slice(key));
    cipher.decrypt(XNonce::from_slice(nonce), Payload { msg: ct, aad }).ok()
}

pub fn subkey(master: &[u8; 32], label: &str) -> Key {
    let hk = Hkdf::<Sha256>::new(None, master);
    let mut out = Zeroizing::new([0u8; 32]);
    hk.expand(label.as_bytes(), out.as_mut()).expect("32 bytes is a valid HKDF length");
    out
}

/// How the objects of one scope (the vault, or one investigation) are sealed and named.
pub enum Codec {
    Sealed { obj: Key, id: Key },
    /// Unencrypted vault: ids are SHA-256, records carry a checksum instead of a tag.
    Plain,
}

impl Codec {
    pub fn sealed(master: &[u8; 32], label: &str) -> Self {
        Codec::Sealed {
            obj: subkey(master, &format!("hush v1 {label} obj")),
            id: subkey(master, &format!("hush v1 {label} id")),
        }
    }

    pub fn is_sealed(&self) -> bool {
        matches!(self, Codec::Sealed { .. })
    }

    pub fn id(&self, kind: u8, data: &[u8]) -> Id {
        match self {
            Codec::Sealed { id, .. } => {
                let mut m = <Hmac<Sha256> as Mac>::new_from_slice(id.as_ref()).expect("any key length");
                m.update(&[kind]);
                m.update(data);
                Id(m.finalize().into_bytes().into())
            }
            Codec::Plain => {
                let mut h = Sha256::new();
                h.update([kind]);
                h.update(data);
                Id(h.finalize().into())
            }
        }
    }

    pub fn seal(&self, aad: &[u8], plain: &[u8]) -> ([u8; 24], Vec<u8>) {
        match self {
            Codec::Sealed { obj, .. } => seal(obj, aad, plain),
            Codec::Plain => {
                let mut out = plain.to_vec();
                out.extend_from_slice(&checksum(aad, plain));
                ([0u8; 24], out)
            }
        }
    }

    pub fn open(&self, nonce: &[u8; 24], aad: &[u8], payload: &[u8]) -> Result<Vec<u8>> {
        match self {
            Codec::Sealed { obj, .. } => {
                open(obj, nonce, aad, payload).ok_or_else(|| Error::Corrupt("enregistrement altéré".into()))
            }
            Codec::Plain => {
                if payload.len() < 16 {
                    return Err(Error::Corrupt("enregistrement trop court".into()));
                }
                let (plain, sum) = payload.split_at(payload.len() - 16);
                if checksum(aad, plain) != sum {
                    return Err(Error::Corrupt("empreinte d'enregistrement fausse".into()));
                }
                Ok(plain.to_vec())
            }
        }
    }
}

fn checksum(aad: &[u8], plain: &[u8]) -> [u8; 16] {
    let mut h = Sha256::new();
    h.update(aad);
    h.update(plain);
    let full: [u8; 32] = h.finalize().into();
    full[..16].try_into().unwrap()
}
