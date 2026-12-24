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

use super::account::AccountKey;
use super::{Vault, B64};
use crate::crypto;
use crate::error::{Error, Result};
use crate::id::{hex, Id};
use crate::model::*;
use crate::unknown;

pub(super) struct Me {
    pub name: String,
    /// Shows who the account is. Investigations never see it: it would link them.
    pub signing: SigningKey,
    pub account: AccountKey,
    /// The key this vault had before accounts were apart: old investigations may know it.
    pub old: Option<SigningKey>,
    pub personas: Vec<Persona>,
    pub extra: Extra,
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

/// Someone as shown to people.
#[derive(Debug, Clone, Serialize)]
pub struct IdentityInfo {
    pub name: String,
    /// Public key, hex.
    pub key: String,
    /// 4 characters, shown after the name: `renard#7F3A`.
    pub fingerprint: String,
    /// The name as others see it: `renard#7F3A`.
    pub handle: String,
    /// The long form, to compare out loud: 8 groups of 4.
    pub fingerprint_long: String,
}

/// The short fingerprint of a public key (hex): 4 upper-case hex digits of its SHA-256.
pub fn fingerprint(key_hex: &str) -> String {
    long_fingerprint(key_hex)[..4].to_string()
}

/// How a member is shown: `renard#7F3A`. The 4 characters come from the key, not from what the
/// member says; a `#` inside the name is dropped, so that nobody can write someone else's.
pub fn handle(name: &str, key_hex: &str) -> String {
    let name: String = name.chars().filter(|c| *c != '#' && !hidden(*c)).collect();
    format!("{}#{}", name.trim(), fingerprint(key_hex))
}

/// Characters that do not show, or that change the order of the others.
fn hidden(c: char) -> bool {
    c.is_control() || matches!(c, '\u{200B}'..='\u{200F}' | '\u{2028}'..='\u{202E}' | '\u{2060}'..='\u{2069}' | '\u{FEFF}')
}

impl IdentityInfo {
    pub(super) fn new(name: &str, k: &SigningKey) -> Self {
        let key = hex(k.verifying_key().as_bytes());
        Self { handle: handle(name, &key), name: name.into(), fingerprint: fingerprint(&key), fingerprint_long: long_fingerprint(&key), key }
    }
}

/// The longest name one can choose, in characters.
const MAX_NAME: usize = 32;

/// A name as chosen by its owner, ready to be shown before its `#7F3A`.
pub(super) fn checked_name(name: &str) -> Result<String> {
    let name = name.trim();
    if name.is_empty() {
        return Err(Error::Invalid("le nom ne peut pas être vide".into()));
    }
    if name.chars().any(|c| c == '#' || hidden(c)) {
        return Err(Error::Invalid("le pseudo ne peut pas contenir « # » : Hush l'ajoute avec tes 4 caractères".into()));
    }
    if name.chars().count() > MAX_NAME {
        return Err(Error::Invalid("le pseudo est trop long : 32 caractères au plus".into()));
    }
    Ok(name.to_string())
}

/// The long form of [`fingerprint`]: 8 groups of 4.
pub fn long_fingerprint(key_hex: &str) -> String {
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
    /// Fields of the version added after signatures.
    #[serde(skip_serializing_if = "Extra::is_empty")]
    newer: Extra,
}

impl Vault {
    /// The account that writes in this vault. Made on first use.
    pub fn identity(&mut self) -> Result<IdentityInfo> {
        self.ensure_identity()?;
        let me = self.me.as_ref().unwrap();
        Ok(IdentityInfo::new(&me.name, &me.signing))
    }

    /// The profile picture, if there is one.
    pub fn photo(&self) -> Result<Option<Vec<u8>>> {
        self.device.photo()
    }

    pub fn set_photo(&mut self, photo: Option<&[u8]>) -> Result<()> {
        self.ensure_identity()?;
        self.device.set_photo(photo)
    }

    /// Shows the picture to the members of one's investigations, or keeps it here.
    pub fn set_photo_shared(&mut self, on: bool) -> Result<()> {
        self.ensure_identity()?;
        self.device.set_photo_shared(on)
    }

    /// A new name; the keys stay, so earlier signatures stay yours.
    pub fn set_identity_name(&mut self, name: impl Into<String>) -> Result<()> {
        self.ensure_identity()?;
        self.device.set_name(&name.into())?;
        self.reload_account()
    }

    /// Puts this vault's identity in the investigation's members, or updates its name there.
    pub(super) fn enlist(&mut self, inv: Uuid) -> Result<()> {
        let (name, signing) = self.signing_for(inv)?;
        let key = hex(signing.verifying_key().as_bytes());
        let onion = self.persona_onion(inv);
        if let Some(w) = self.work.get_mut(&inv) {
            match w.tree.members.iter_mut().find(|m| m.key == key) {
                Some(m) => {
                    m.name = name;
                    m.onion = onion;
                }
                None => w.tree.members.push(Member { name, key, since: Utc::now(), onion, extra: Extra::new() }),
            }
        }
        Ok(())
    }

    /// The account's public key, hex: the one this vault had before accounts were apart, if any.
    pub fn my_key(&self) -> Option<String> {
        self.me.as_ref().map(|m| hex(m.old.as_ref().unwrap_or(&m.signing).verifying_key().as_bytes()))
    }

    // ── one face per investigation ───────────────────────────────────────────

    pub(super) fn persona(&self, inv: Uuid) -> Option<&Persona> {
        self.me.as_ref()?.personas.iter().find(|p| p.investigation == Some(inv))
    }

    /// The name and key this vault signs with in an investigation: its own face there, or for an
    /// investigation that has none yet, the vault's old key, else the one the account computes.
    pub(super) fn signing_for(&self, inv: Uuid) -> Result<(String, SigningKey)> {
        let me = self.me.as_ref().ok_or_else(|| Error::Invalid("pas d'identité".into()))?;
        Ok(match self.persona(inv) {
            Some(p) => (p.name.clone().unwrap_or_else(|| me.name.clone()), persona_key(&p.secret)?),
            None => match &me.old {
                Some(old) => (me.name.clone(), old.clone()),
                None => (me.name.clone(), persona_key(&derived_persona(&me.account, inv).secret)?),
            },
        })
    }

    /// Every key (hex) this account may be known by in an investigation it is not acting in yet.
    pub(super) fn possible_keys(&self, inv: Uuid) -> Vec<String> {
        let mut keys: Vec<String> = self.key_for(inv).into_iter().collect();
        if let (Some(me), None) = (&self.me, self.persona(inv)) {
            keys.extend(key_of_seed(&derived_persona(&me.account, inv).secret));
        }
        keys
    }

    /// This vault's public key (hex) in an investigation.
    pub fn key_for(&self, inv: Uuid) -> Option<String> {
        self.signing_for(inv).ok().map(|(_, k)| hex(k.verifying_key().as_bytes()))
    }

    pub(super) fn sign_for(&self, inv: Uuid, msg: &[u8]) -> Result<String> {
        Ok(B64.encode(self.signing_for(inv)?.1.sign(msg).to_bytes()))
    }

    /// Signs with whichever of this vault's keys is `key` (the vault's, or one of its faces).
    pub(super) fn sign_as(&self, key: &str, msg: &[u8]) -> Result<String> {
        let me = self.me.as_ref().ok_or_else(|| Error::Invalid("pas d'identité".into()))?;
        let k = if let Some(old) = me.old.as_ref().filter(|o| hex(o.verifying_key().as_bytes()) == key) {
            old.clone()
        } else {
            let p = me.personas.iter().find(|p| persona_key(&p.secret).is_ok_and(|k| hex(k.verifying_key().as_bytes()) == key));
            persona_key(&p.ok_or_else(|| Error::Invalid("clé inconnue".into()))?.secret)?
        };
        Ok(B64.encode(k.sign(msg).to_bytes()))
    }

    /// This vault's face in an investigation, as shown to people (made if needed).
    pub fn identity_for(&mut self, inv: Uuid) -> Result<IdentityInfo> {
        self.ensure_persona(inv)?;
        let (name, k) = self.signing_for(inv)?;
        Ok(IdentityInfo::new(&name, &k))
    }

    /// A name shown in this investigation only (None: the vault's name).
    pub fn set_persona_name(&mut self, inv: Uuid, name: Option<String>) -> Result<()> {
        let name = name.filter(|n| !n.trim().is_empty()).map(|n| checked_name(&n)).transpose()?;
        self.ensure_persona(inv)?;
        let me = self.me.as_mut().unwrap();
        if let Some(p) = me.personas.iter_mut().find(|p| p.investigation == Some(inv)) {
            p.name = name;
        }
        self.store_side()?;
        if self.root.investigations.contains_key(&inv) {
            self.refresh_card(inv, true)?;
        }
        Ok(())
    }

    /// Gives this vault a face of its own in an investigation, the first time it acts there. In an
    /// investigation where the vault's key already had a role, a decision signed by that key moves
    /// the role to the new one. The account computes this face from the investigation's number, so
    /// it is the same on every device, and one already in the investigation is found again.
    pub(super) fn ensure_persona(&mut self, inv: Uuid) -> Result<()> {
        self.ensure_identity()?;
        if self.persona(inv).is_some() {
            return Ok(());
        }
        let me = self.me.as_ref().unwrap();
        let mut p = derived_persona(&me.account, inv);
        let old = me.old.as_ref().map(|k| hex(k.verifying_key().as_bytes()));
        if let Some(old) = old.filter(|_| self.root.investigations.contains_key(&inv)) {
            let g = self.governance(inv)?;
            let new_key = persona_key(&p.secret)?;
            let new = hex(new_key.verifying_key().as_bytes());
            if !g.open && g.role(&old).is_some() && !g.excluded.contains(&new) {
                let proof = B64.encode(new_key.sign(&rekey_message(inv, &old, &new)).to_bytes());
                self.decide(inv, Act::Rekey { new, proof })?;
                p.legacy = true;
            }
        }
        self.me.as_mut().unwrap().personas.push(p);
        self.store_side()?;
        self.govs.remove(&inv);
        self.write_root()
    }

    /// The face used to come in through a link of a past version, that does not say to which
    /// investigation (kept while waiting at the door).
    pub(super) fn joining_persona(&mut self, token_hash: &str) -> Result<(String, String)> {
        self.ensure_identity()?;
        let me = self.me.as_mut().unwrap();
        // coming back through the same link: the same face
        if !me.personas.iter().any(|p| p.token_hash.as_deref() == Some(token_hash)) {
            me.personas.push(new_persona(None, Some(token_hash.to_string())));
            self.store_side()?;
        }
        let me = self.me.as_ref().unwrap();
        let p = me.personas.iter().find(|p| p.token_hash.as_deref() == Some(token_hash)).unwrap();
        Ok((hex(persona_key(&p.secret)?.verifying_key().as_bytes()), p.onion_secret.clone()))
    }

    /// Once in, the face used at the door becomes the one of this investigation.
    pub(super) fn bind_persona(&mut self, token_hash: &str, inv: Uuid) -> Result<()> {
        let me = self.me.as_mut().unwrap();
        if let Some(p) = me.personas.iter_mut().find(|p| p.token_hash.as_deref() == Some(token_hash) && p.investigation.is_none()) {
            p.investigation = Some(inv);
        }
        // the one it had there before, if it was gone from this vault, is over
        me.personas.retain(|p| p.investigation != Some(inv) || p.token_hash.as_deref() == Some(token_hash));
        self.store_side()?;
        self.govs.remove(&inv);
        Ok(())
    }

    /// The investigation's own `.onion` address, while sync is on.
    pub(super) fn persona_onion(&self, inv: Uuid) -> Option<String> {
        if !self.sync_info().enabled {
            return None;
        }
        self.persona(inv).and_then(|p| onion_of(&p.onion_secret))
    }

    /// Whether this vault answered at its own address in the investigation before it had a face there.
    pub(super) fn legacy_door(&self, inv: Uuid) -> bool {
        self.persona(inv).is_none_or(|p| p.legacy)
    }

    /// The Tor addresses to open: one per investigation with other members or a link still valid,
    /// as (investigation, onion seed).
    pub fn doors(&mut self) -> Result<Vec<(Uuid, zeroize::Zeroizing<[u8; 32]>)>> {
        if !self.sync_info().enabled {
            return Ok(vec![]);
        }
        let invs: Vec<Uuid> = self.root.investigations.keys().copied().collect();
        let mut out = Vec::new();
        for inv in invs {
            let g = self.governance(inv)?;
            let mine = self.key_for(inv);
            let others = g.roles.keys().any(|k| Some(k) != mine.as_ref());
            if !(others || self.has_valid_link(inv)) || !g.can(mine.as_deref(), Role::Reader) {
                continue;
            }
            self.ensure_persona(inv)?;
            let p = self.persona(inv).unwrap();
            out.push((inv, decode_seed(&p.onion_secret)?));
        }
        Ok(out)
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
        let d = crypto::sha256(&unknown::signed_bytes(&item, &unknown::ITEM)?);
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
        Ok(crypto::sha256(&unknown::signed_bytes(&t, &unknown::TREE)?))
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
            newer: unknown::newer_fields(v)?,
        };
        Ok(crypto::sha256(&unknown::signed_bytes(&payload, &unknown::PAYLOAD)?))
    }

    pub(super) fn sign_version(&mut self, v: &mut Version, tree: &Tree) -> Result<()> {
        let (name, signing) = self.signing_for(v.investigation)?;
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

fn new_persona(investigation: Option<Uuid>, token_hash: Option<String>) -> Persona {
    Persona {
        investigation,
        token_hash,
        secret: B64.encode(crypto::random_bytes::<32>()),
        onion_secret: B64.encode(crypto::random_bytes::<32>()),
        name: None,
        legacy: false,
        derived: false,
        created: Utc::now(),
        extra: Extra::new(),
    }
}

/// The account's face in an investigation, computed from its key and the investigation's number.
fn derived_persona(account: &AccountKey, inv: Uuid) -> Persona {
    Persona {
        investigation: Some(inv),
        token_hash: None,
        secret: B64.encode(*account.derive(&format!("hush v2 enquete {inv} signature"))),
        onion_secret: B64.encode(*account.derive(&format!("hush v2 enquete {inv} tor"))),
        name: None,
        legacy: false,
        derived: true,
        created: Utc::now(),
        extra: Extra::new(),
    }
}

/// The public key (hex) of a secret one.
pub(super) fn key_of_seed(secret: &str) -> Result<String> {
    Ok(hex(persona_key(secret)?.verifying_key().as_bytes()))
}

/// A face that comes from a backup. Its Tor address too, so that the others still find it.
pub(super) fn persona_of(account: &AccountKey, inv: Uuid, kept: &KeptPlace) -> Persona {
    let computed = derived_persona(account, inv);
    let onion_secret = kept.onion_secret.clone().filter(|s| decode_seed(s).is_ok()).unwrap_or(computed.onion_secret.clone());
    Persona { secret: kept.secret.clone(), onion_secret, derived: false, ..computed }
}

fn persona_key(secret: &str) -> Result<SigningKey> {
    Ok(SigningKey::from_bytes(&*decode_seed(secret)?))
}

pub(super) fn decode_seed(s: &str) -> Result<zeroize::Zeroizing<[u8; 32]>> {
    let raw = zeroize::Zeroizing::new(B64.decode(s).map_err(|_| Error::Corrupt("clé illisible".into()))?);
    Ok(zeroize::Zeroizing::new(raw.as_slice().try_into().map_err(|_| Error::Corrupt("clé de mauvaise taille".into()))?))
}

/// What the new key signs when a role moves to it.
pub(super) fn rekey_message(inv: Uuid, old: &str, new: &str) -> Vec<u8> {
    crypto::sha256(format!("hush-rekey-1\n{inv}\n{old}\n{new}").as_bytes()).to_vec()
}

/// The v3 `.onion` address of an onion service whose Ed25519 seed is `seed` (base64).
pub(super) fn onion_of(seed: &str) -> Option<String> {
    let k = SigningKey::from_bytes(&*decode_seed(seed).ok()?);
    Some(onion_address(k.verifying_key().as_bytes()))
}

/// rend-spec-v3: base32(key | checksum | version), checksum = SHA3-256(".onion checksum" | key | version)[..2].
pub fn onion_address(public: &[u8; 32]) -> String {
    use sha3::Digest;
    let mut h = sha3::Sha3_256::new();
    h.update(b".onion checksum");
    h.update(public);
    h.update([3u8]);
    let sum = h.finalize();
    let mut raw = public.to_vec();
    raw.extend_from_slice(&sum[..2]);
    raw.push(3);
    format!("{}.onion", super::sync::base32(&raw))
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
        } else if let Some(o) = out.iter_mut().find(|o| o.key == m.key) {
            if o.onion.is_none() {
                o.onion = m.onion.clone();
            }
            for (k, v) in &m.extra {
                o.extra.entry(k.clone()).or_insert_with(|| v.clone());
            }
        }
    }
    out
}
