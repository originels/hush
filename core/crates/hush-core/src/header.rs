//! The 1024-byte header and its 8 key slots (FORMAT.md §2.3, §3.1).

use crate::crypto::{self, KdfParams, Key};
use crate::error::{Error, Result};

pub const HEADER_LEN: usize = 1024;
pub const MAGIC: &[u8; 8] = b"HUSHVLT\0";
pub const VERSION: u16 = 1;
pub const SLOTS: usize = 8;
const SLOT_LEN: usize = 72;
const SLOTS_AT: usize = 77;
const KDF_ARGON2ID: u8 = 1;

/// Fixed slots: the password, then the recovery key. The others stay random.
pub const SLOT_PASSWORD: usize = 0;
pub const SLOT_RECOVERY: usize = 1;

pub mod flags {
    pub const KEYFILE: u16 = 1;
    pub const PLAIN: u16 = 2;
    pub const HARDWARE: u16 = 4;
    pub const DEVICE: u16 = 8;
    /// What the file is for, when it is not a vault to work in: read before any password is asked.
    pub const SHARE: u16 = 16;
    pub const BACKUP: u16 = 32;
    pub const KNOWN: u16 = KEYFILE | PLAIN | HARDWARE | DEVICE | SHARE | BACKUP;
}

#[derive(Clone)]
pub struct Header {
    pub bytes: [u8; HEADER_LEN],
}

/// What can be read about a vault without its password.
#[derive(Debug, Clone, serde::Serialize)]
pub struct HeaderInfo {
    pub version: u16,
    /// `vault`, `share` or `backup`.
    pub purpose: &'static str,
    pub encrypted: bool,
    pub keyfile: bool,
    pub hardware_key: bool,
    pub device_key: bool,
    pub kdf_mem_kib: u32,
    pub kdf_passes: u32,
    pub kdf_lanes: u32,
}

impl Header {
    pub fn new_sealed(vault_id: [u8; 16], flag_bits: u16, kdf: KdfParams, salt: [u8; 32]) -> Self {
        let mut bytes: [u8; HEADER_LEN] = [0; HEADER_LEN];
        bytes.copy_from_slice(&random_vec(HEADER_LEN));
        bytes[0..8].copy_from_slice(MAGIC);
        bytes[8..10].copy_from_slice(&VERSION.to_le_bytes());
        bytes[10..12].copy_from_slice(&(flag_bits & !flags::PLAIN).to_le_bytes());
        bytes[12..28].copy_from_slice(&vault_id);
        bytes[28] = KDF_ARGON2ID;
        bytes[29..33].copy_from_slice(&kdf.mem_kib.to_le_bytes());
        bytes[33..37].copy_from_slice(&kdf.passes.to_le_bytes());
        bytes[37..41].copy_from_slice(&kdf.lanes.to_le_bytes());
        bytes[41..73].copy_from_slice(&salt);
        bytes[73..77].fill(0);
        Self { bytes }
    }

    pub fn new_plain(vault_id: [u8; 16]) -> Self {
        let mut bytes = [0u8; HEADER_LEN];
        bytes[0..8].copy_from_slice(MAGIC);
        bytes[8..10].copy_from_slice(&VERSION.to_le_bytes());
        bytes[10..12].copy_from_slice(&flags::PLAIN.to_le_bytes());
        bytes[12..28].copy_from_slice(&vault_id);
        let sum = crypto::sha256(&bytes[0..SLOTS_AT]);
        bytes[SLOTS_AT..SLOTS_AT + 16].copy_from_slice(&sum[..16]);
        Self { bytes }
    }

    pub fn parse(raw: &[u8]) -> Result<Self> {
        if raw.len() < HEADER_LEN || &raw[0..8] != MAGIC {
            return Err(Error::NotAHush);
        }
        let mut bytes = [0u8; HEADER_LEN];
        bytes.copy_from_slice(&raw[..HEADER_LEN]);
        let h = Self { bytes };
        let version = u16::from_le_bytes([bytes[8], bytes[9]]);
        if version != VERSION {
            return Err(Error::UnsupportedVersion(version));
        }
        if h.flags() & !flags::KNOWN != 0 {
            return Err(Error::UnsupportedVersion(version));
        }
        if h.is_plain() {
            let sum = crypto::sha256(&bytes[0..SLOTS_AT]);
            if bytes[SLOTS_AT..SLOTS_AT + 16] != sum[..16] {
                return Err(Error::Corrupt("en-tête abîmé".into()));
            }
        } else {
            if bytes[28] != KDF_ARGON2ID {
                return Err(Error::Corrupt("dérivation de clé inconnue".into()));
            }
            h.kdf().validate()?;
        }
        Ok(h)
    }

    pub fn flags(&self) -> u16 {
        u16::from_le_bytes([self.bytes[10], self.bytes[11]])
    }

    pub fn is_plain(&self) -> bool {
        self.flags() & flags::PLAIN != 0
    }

    pub fn vault_id(&self) -> [u8; 16] {
        self.bytes[12..28].try_into().unwrap()
    }

    pub fn kdf(&self) -> KdfParams {
        let u = |at: usize| u32::from_le_bytes(self.bytes[at..at + 4].try_into().unwrap());
        KdfParams { mem_kib: u(29), passes: u(33), lanes: u(37) }
    }

    pub fn salt(&self) -> [u8; 32] {
        self.bytes[41..73].try_into().unwrap()
    }

    pub fn info(&self) -> HeaderInfo {
        let f = self.flags();
        let k = self.kdf();
        HeaderInfo {
            version: VERSION,
            purpose: match f {
                _ if f & flags::BACKUP != 0 => "backup",
                _ if f & flags::SHARE != 0 => "share",
                _ => "vault",
            },
            encrypted: !self.is_plain(),
            keyfile: f & flags::KEYFILE != 0,
            hardware_key: f & flags::HARDWARE != 0,
            device_key: f & flags::DEVICE != 0,
            kdf_mem_kib: if self.is_plain() { 0 } else { k.mem_kib },
            kdf_passes: if self.is_plain() { 0 } else { k.passes },
            kdf_lanes: if self.is_plain() { 0 } else { k.lanes },
        }
    }

    /// Password slots are bound to the whole fixed part (KDF, salt, flags): weaken one, open nothing.
    fn password_aad(&self, slot: usize) -> Vec<u8> {
        let mut aad = self.bytes[0..SLOTS_AT].to_vec();
        aad.push(slot as u8);
        aad
    }

    /// The recovery slot does not use the KDF, so it survives a password or factor change.
    fn recovery_aad(&self, slot: usize) -> Vec<u8> {
        let mut aad = self.bytes[0..10].to_vec();
        aad.extend_from_slice(&self.bytes[12..28]);
        aad.extend_from_slice(b"recovery");
        aad.push(slot as u8);
        aad
    }

    fn write_slot(&mut self, slot: usize, nonce: [u8; 24], ct: &[u8]) {
        let at = SLOTS_AT + slot * SLOT_LEN;
        self.bytes[at..at + 24].copy_from_slice(&nonce);
        self.bytes[at + 24..at + SLOT_LEN].copy_from_slice(ct);
    }

    fn slot(&self, slot: usize) -> ([u8; 24], &[u8]) {
        let at = SLOTS_AT + slot * SLOT_LEN;
        (self.bytes[at..at + 24].try_into().unwrap(), &self.bytes[at + 24..at + SLOT_LEN])
    }

    pub fn seal_password_slot(&mut self, kek: &[u8; 32], dek: &[u8; 32]) {
        let (n, ct) = crypto::seal(kek, &self.password_aad(SLOT_PASSWORD), dek);
        self.write_slot(SLOT_PASSWORD, n, &ct);
    }

    pub fn seal_recovery_slot(&mut self, r: &[u8; 32], dek: &[u8; 32]) {
        let (n, ct) = crypto::seal(r, &self.recovery_aad(SLOT_RECOVERY), dek);
        self.write_slot(SLOT_RECOVERY, n, &ct);
    }

    pub fn clear_slot(&mut self, slot: usize) {
        let at = SLOTS_AT + slot * SLOT_LEN;
        self.bytes[at..at + SLOT_LEN].copy_from_slice(&random_vec(SLOT_LEN));
    }

    /// Tries every slot: which ones are in use cannot be seen from outside.
    pub fn unwrap_with_kek(&self, kek: &[u8; 32]) -> Option<Key> {
        (0..SLOTS).find_map(|i| {
            let (n, ct) = self.slot(i);
            to_key(crypto::open(kek, &n, &self.password_aad(i), ct)?)
        })
    }

    pub fn unwrap_with_recovery(&self, r: &[u8; 32]) -> Option<Key> {
        (0..SLOTS).find_map(|i| {
            let (n, ct) = self.slot(i);
            to_key(crypto::open(r, &n, &self.recovery_aad(i), ct)?)
        })
    }

    /// The same slots under a new salt, KDF and factors (password change).
    pub fn rekeyed(&self, flag_bits: u16, kdf: KdfParams, salt: [u8; 32]) -> Self {
        let mut h = Header::new_sealed(self.vault_id(), flag_bits, kdf, salt);
        let from = SLOTS_AT;
        let to = SLOTS_AT + SLOTS * SLOT_LEN;
        h.bytes[from..to].copy_from_slice(&self.bytes[from..to]);
        h
    }
}

fn to_key(v: Vec<u8>) -> Option<Key> {
    let arr: [u8; 32] = v.try_into().ok()?;
    Some(zeroize::Zeroizing::new(arr))
}

fn random_vec(n: usize) -> Vec<u8> {
    let mut v = vec![0u8; n];
    rand::RngCore::fill_bytes(&mut rand::rngs::OsRng, &mut v);
    v
}
