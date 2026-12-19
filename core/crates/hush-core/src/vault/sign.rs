//! Who wrote what: the vault's identity, the members of an investigation, signed versions
//! (docs/SYNC.md §1 and §4.5).
//!
//! A version is signed over a digest that does not depend on how a file encodes objects
//! (object ids differ between an encrypted and an unencrypted vault), so a signature stays
//! valid in every copy of the investigation.

use std::collections::HashMap;

use base64::Engine;
use chrono::Utc;
use ed25519_dalek::{Signature, Signer, SigningKey, Verifier, VerifyingKey};
use serde::Serialize;
use uuid::Uuid;

use super::{Vault, B64};
use crate::crypto;
use crate::error::{Error, Result};
use crate::id::{hex, Id};
use crate::model::*;

pub(super) struct Me {
    pub name: String,
    pub signing: SigningKey,
}

/// How far a version can be trusted.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Trust {
    /// Signed, and the signature matches what the version says.
    Verified,
    /// Made before signatures existed.
    Unsigned,
    /// Signed, but the version was changed afterwards, or the signature is not the signer's.
    Invalid,
}

/// This vault's identity as shown to people.
#[derive(Debug, Clone, Serialize)]
pub struct IdentityInfo {
    pub name: String,
    /// Public key, hex.
    pub key: String,
    /// 4 characters, shown after the name: `renard · 7F3A`.
    pub fingerprint: String,
    /// The long form, to compare out loud: 8 groups of 4.
    pub fingerprint_long: String,
}

/// The short fingerprint of a public key (hex): 4 upper-case hex digits of its SHA-256.
pub fn fingerprint(key_hex: &str) -> String {
    long_fingerprint(key_hex)[..4].to_string()
}

fn long_fingerprint(key_hex: &str) -> String {
    let h = hex(&crypto::sha256(key_hex.as_bytes())).to_uppercase();
    h.as_bytes()[..32].chunks(4).map(|c| std::str::from_utf8(c).unwrap()).collect::<Vec<_>>().join(" ")
}

/// What a signature covers.
#[derive(Serialize)]
struct Payload<'a> {
    investigation: Uuid,
    tree: String,
    parents: Vec<String>,
    author: &'a str,
    signer: &'a str,
    date: &'a chrono::DateTime<Utc>,
    kind: VersionKind,
    message: &'a str,
    actions: &'a [Action],
}

impl Vault {
    pub(super) fn load_identity(&mut self) -> Result<()> {
        if let Some(id) = self.root.identity {
            let ident: Identity = self.get_json(id, kind::IDENTITY)?;
            let raw = zeroize::Zeroizing::new(
                B64.decode(&ident.secret).map_err(|_| Error::Corrupt("identité illisible".into()))?,
            );
            let bytes: [u8; 32] =
                raw.as_slice().try_into().map_err(|_| Error::Corrupt("identité de mauvaise taille".into()))?;
            self.author = ident.name.clone();
            self.me = Some(Me { name: ident.name, signing: SigningKey::from_bytes(&bytes) });
        }
        Ok(())
    }

    /// Makes this vault's identity the first time it writes: a new key, named after the author.
    pub(super) fn ensure_identity(&mut self) -> Result<()> {
        if self.me.is_none() {
            let signing = SigningKey::from_bytes(&crypto::random_bytes::<32>());
            self.store_identity(self.author.clone(), &signing)?;
            self.me = Some(Me { name: self.author.clone(), signing });
        }
        Ok(())
    }

    fn store_identity(&mut self, name: String, signing: &SigningKey) -> Result<()> {
        let ident = Identity { name, secret: B64.encode(signing.to_bytes()), created: Utc::now() };
        let id = self.put_json(None, kind::IDENTITY, &ident)?;
        self.root.identity = Some(id);
        self.root_dirty = true;
        Ok(())
    }

    /// Who writes in this vault. Made (and saved) on first use.
    pub fn identity(&mut self) -> Result<IdentityInfo> {
        if self.me.is_none() {
            self.ensure_identity()?;
            self.write_root()?;
        }
        let me = self.me.as_ref().unwrap();
        let key = hex(me.signing.verifying_key().as_bytes());
        Ok(IdentityInfo { name: me.name.clone(), fingerprint: fingerprint(&key), fingerprint_long: long_fingerprint(&key), key })
    }

    /// A new name; the key stays, so earlier signatures stay yours.
    pub fn set_identity_name(&mut self, name: impl Into<String>) -> Result<()> {
        let name = name.into().trim().to_string();
        if name.is_empty() {
            return Err(Error::Invalid("le nom ne peut pas être vide".into()));
        }
        self.ensure_identity()?;
        let signing = self.me.as_ref().unwrap().signing.clone();
        self.store_identity(name.clone(), &signing)?;
        self.me.as_mut().unwrap().name = name.clone();
        self.author = name;
        self.write_root()
    }

    /// Puts this vault's identity in the investigation's members, or updates its name there.
    pub(super) fn enlist(&mut self, inv: Uuid) -> Result<()> {
        let (name, key) = {
            let me = self.me.as_ref().unwrap();
            (me.name.clone(), hex(me.signing.verifying_key().as_bytes()))
        };
        let onion = self.my_onion();
        if let Some(w) = self.work.get_mut(&inv) {
            match w.tree.members.iter_mut().find(|m| m.key == key) {
                Some(m) => {
                    m.name = name;
                    m.onion = onion;
                }
                None => w.tree.members.push(Member { name, key, since: Utc::now(), onion }),
            }
        }
        Ok(())
    }

    /// This vault's public key, hex.
    pub fn my_key(&self) -> Option<String> {
        self.me.as_ref().map(|m| hex(m.signing.verifying_key().as_bytes()))
    }

    pub(super) fn sign_bytes(&self, msg: &[u8]) -> Result<String> {
        let me = self.me.as_ref().ok_or_else(|| Error::Invalid("pas d'identité".into()))?;
        Ok(B64.encode(me.signing.sign(msg).to_bytes()))
    }

    // ── digests and signatures ───────────────────────────────────────────────

    fn item_digest(&mut self, id: Id) -> Result<[u8; 32]> {
        if let Some(d) = self.digests.get(&id) {
            return Ok(*d);
        }
        let mut item: Item = self.get_json(id, kind::ITEM)?;
        // the file's own SHA-256 is in the item; its object id depends on the encoding
        if let Some(f) = &mut item.file {
            f.id = Id([0; 32]);
        }
        let d = crypto::sha256(&serde_json::to_vec(&item)?);
        self.digests.insert(id, d);
        Ok(d)
    }

    fn tree_digest(&mut self, tree: &Tree) -> Result<[u8; 32]> {
        let mut t = tree.clone();
        for v in t.items.values_mut().chain(t.trash.values_mut()) {
            *v = Id(self.item_digest(*v)?);
        }
        for c in &mut t.conflicts {
            c.ours = Id(self.item_digest(c.ours)?);
            c.theirs = Id(self.item_digest(c.theirs)?);
        }
        Ok(crypto::sha256(&serde_json::to_vec(&t)?))
    }

    fn version_digest(&mut self, v: &Version, tree: &Tree) -> Result<[u8; 32]> {
        let tree_d = hex(&self.tree_digest(tree)?);
        let mut parents = Vec::with_capacity(v.parents.len());
        for p in &v.parents {
            let pv: Version = self.get_json(*p, kind::VERSION)?;
            // versions made before signatures have no digest: the chain starts after them
            parents.push(pv.digest.unwrap_or_else(|| "sans-signature".into()));
        }
        let payload = Payload {
            investigation: v.investigation,
            tree: tree_d,
            parents,
            author: &v.author,
            signer: v.signer.as_deref().unwrap_or(""),
            date: &v.date,
            kind: v.kind,
            message: &v.message,
            actions: &v.actions,
        };
        Ok(crypto::sha256(&serde_json::to_vec(&payload)?))
    }

    pub(super) fn sign_version(&mut self, v: &mut Version, tree: &Tree) -> Result<()> {
        let (name, signing) = {
            let me = self.me.as_ref().ok_or_else(|| Error::Invalid("pas d'identité".into()))?;
            (me.name.clone(), me.signing.clone())
        };
        v.author = name;
        v.signer = Some(hex(signing.verifying_key().as_bytes()));
        let d = self.version_digest(v, tree)?;
        v.digest = Some(hex(&d));
        v.signature = Some(B64.encode(signing.sign(&d).to_bytes()));
        Ok(())
    }

    /// Checks a version's signature against what it says now.
    pub fn verify(&mut self, id: Id) -> Result<Trust> {
        if let Some(t) = self.trust.get(&id) {
            return Ok(*t);
        }
        let v: Version = self.get_json(id, kind::VERSION)?;
        let t = match (&v.signer, &v.signature, &v.digest) {
            (None, None, None) => Trust::Unsigned,
            (Some(signer), Some(sig), Some(digest)) => {
                let tree: Tree = self.get_json(v.tree, kind::TREE)?;
                let d = self.version_digest(&v, &tree)?;
                if hex(&d) != *digest {
                    Trust::Invalid
                } else {
                    match (decode_pub(signer), B64.decode(sig).ok().and_then(|b| Signature::from_slice(&b).ok())) {
                        (Some(k), Some(s)) if k.verify(&d, &s).is_ok() => Trust::Verified,
                        _ => Trust::Invalid,
                    }
                }
            }
            _ => Trust::Invalid,
        };
        self.trust.insert(id, t);
        Ok(t)
    }
}

/// Checks an Ed25519 signature (base64) by a public key (hex).
pub(super) fn verify_bytes(key_hex: &str, msg: &[u8], sig: &str) -> bool {
    match (decode_pub(key_hex), B64.decode(sig).ok().and_then(|b| Signature::from_slice(&b).ok())) {
        (Some(k), Some(s)) => k.verify(msg, &s).is_ok(),
        _ => false,
    }
}

fn decode_pub(h: &str) -> Option<VerifyingKey> {
    let bytes = crate::id::unhex(h)?;
    VerifyingKey::from_bytes(&bytes.try_into().ok()?).ok()
}

/// Members of both sides, ours first.
pub(super) fn merge_members(o: &[Member], t: &[Member]) -> Vec<Member> {
    let mut out = o.to_vec();
    let mut seen: HashMap<String, ()> = out.iter().map(|m| (m.key.clone(), ())).collect();
    for m in t {
        if seen.insert(m.key.clone(), ()).is_none() {
            out.push(m.clone());
        } else if let Some(o) = out.iter_mut().find(|o| o.key == m.key && o.onion.is_none()) {
            o.onion = m.onion.clone();
        }
    }
    out
}
