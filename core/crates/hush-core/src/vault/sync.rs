//! Syncing an investigation with another member's vault (docs/SYNC.md, step 3).
//!
//! The stream comes from Tor (crate hush-net); here it is any `Read + Write`, so the protocol is
//! tested without a network. One session, started by the side that wants news:
//!
//! 1. `Hello`: who I am (name, public key, my onion address) and what I ask for: an investigation
//!    I am a member of, or a one-time invitation token.
//! 2. `Welcome`: the other vault's key and its signature of my nonce. `Proof`: my signature of its
//!    nonce. Each side has shown it holds its key; the server checks I am a member (or invited).
//! 3. I send my copy of the investigation, the server merges it, and sends its copy back, which
//!    now holds everything: my side moves forward to it. Both copies end the session equal.
//!
//! A copy travels as a share package (an ordinary `.hush` holding one investigation), so the
//! merge is the one already used for shares by file.

use std::fs::{self, File};
use std::io::{self, Read, Write};
use std::path::PathBuf;
use std::sync::{Mutex, MutexGuard};

use base64::Engine;
use chrono::{Duration, Utc};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use super::share::Received;
use super::sign::verify_bytes;
use super::{Vault, B64};
use crate::crypto::{self, KdfParams};
use crate::error::{Error, Result};
use crate::id::hex;
use crate::model::*;

const PROTO: u32 = 1;
/// An invitation is valid this long.
const INVITE_DAYS: i64 = 2;
const MAX_MESSAGE: u32 = 1 << 20;
/// Lower-case base32, as in onion addresses.
const B32: &[u8; 32] = b"abcdefghijklmnopqrstuvwxyz234567";

/// Tor sync, as the settings show it.
#[derive(Debug, Clone, Serialize)]
pub struct SyncInfo {
    pub enabled: bool,
    /// `xxxx.onion`, once the service has been started once.
    pub address: Option<String>,
    /// Whether sync was ever turned on or off for this vault. Until then the app turns it on by
    /// itself; after that it follows the choice.
    pub chosen: bool,
}

/// What a session asks for.
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Ask {
    /// An investigation both vaults are members of.
    Investigation(Uuid),
    /// The token of an invitation.
    Join(String),
}

#[derive(Serialize, Deserialize)]
#[serde(tag = "t", rename_all = "snake_case")]
enum Msg {
    Hello { proto: u32, ask: Ask, name: String, key: String, onion: Option<String>, nonce: String },
    Welcome { investigation: Uuid, title: String, key: String, nonce: String, sig: String },
    Proof { sig: String },
    Admitted,
    /// A copy of the investigation follows: `size` bytes, opened with `code`. Size 0: no copy.
    Offer { size: u64, code: String },
    Refused { message: String },
}

impl Vault {
    pub(super) fn load_sync(&mut self) -> Result<()> {
        if let Some(id) = self.root.sync {
            self.sync = self.get_json(id, kind::SYNC)?;
        }
        Ok(())
    }

    fn store_sync(&mut self) -> Result<()> {
        let st = self.sync.clone();
        let id = self.put_json(None, kind::SYNC, &st)?;
        self.root.sync = Some(id);
        self.root_dirty = true;
        self.write_root()
    }

    pub fn sync_info(&self) -> SyncInfo {
        SyncInfo { enabled: self.sync.enabled, address: self.sync.address.clone(), chosen: self.root.sync.is_some() }
    }

    /// Turns Tor sync on or off. The onion address is made once and kept.
    pub fn set_sync_enabled(&mut self, on: bool) -> Result<()> {
        if on && self.sync.onion_secret.is_empty() {
            self.sync.onion_secret = B64.encode(crypto::random_bytes::<32>());
        }
        self.sync.enabled = on;
        self.store_sync()
    }

    /// The onion service's secret seed, while sync is on.
    pub fn onion_secret(&self) -> Option<zeroize::Zeroizing<[u8; 32]>> {
        if !self.sync.enabled {
            return None;
        }
        let raw = zeroize::Zeroizing::new(B64.decode(&self.sync.onion_secret).ok()?);
        Some(zeroize::Zeroizing::new(raw.as_slice().try_into().ok()?))
    }

    /// The address Tor computed from the secret, kept so invitations can name it.
    pub fn set_onion_address(&mut self, address: &str) -> Result<()> {
        if self.sync.address.as_deref() != Some(address) {
            self.sync.address = Some(address.to_string());
            self.store_sync()?;
        }
        Ok(())
    }

    pub(super) fn my_onion(&self) -> Option<String> {
        if self.sync.enabled { self.sync.address.clone() } else { None }
    }

    /// A one-time invitation into an investigation: `hush:<onion address>:<secret>`.
    pub fn invite(&mut self, inv: Uuid) -> Result<String> {
        if !self.root.investigations.contains_key(&inv) {
            return Err(Error::NotFound("enquête".into()));
        }
        let address = self
            .my_onion()
            .ok_or_else(|| Error::Invalid("active la synchronisation par Tor pour inviter quelqu'un".into()))?;
        let token = base32(&crypto::random_bytes::<15>());
        let now = Utc::now();
        self.sync.invites.retain(|i| i.expires > now);
        self.sync.invites.push(Invite {
            investigation: inv,
            token_hash: token_hash(&token),
            expires: now + Duration::days(INVITE_DAYS),
        });
        self.store_sync()?;
        Ok(format!("hush:{}:{token}", address.trim_end_matches(".onion")))
    }

    fn invited(&self, token: &str) -> Option<Uuid> {
        let h = token_hash(token);
        let now = Utc::now();
        self.sync.invites.iter().find(|i| i.token_hash == h && i.expires > now).map(|i| i.investigation)
    }

    /// Adds someone to an investigation's members, or updates their address.
    fn admit(&mut self, inv: Uuid, m: Member) -> Result<()> {
        let w = self.load(inv)?;
        match w.tree.members.iter_mut().find(|x| x.key == m.key) {
            Some(x) if m.onion.is_some() && x.onion != m.onion => {
                x.onion = m.onion;
                w.actions.push(super::act("member", None, &x.name.clone()));
            }
            Some(_) => return Ok(()),
            None => {
                w.actions.push(super::act("join", None, &m.name));
                w.tree.members.push(m);
            }
        }
        self.save()
    }

    /// Other members of an investigation that can be reached over Tor: (name, address).
    pub fn peers(&mut self, inv: Uuid) -> Result<Vec<(String, String)>> {
        let me = self.my_key();
        let tree = self.investigation(inv)?;
        Ok(tree
            .members
            .into_iter()
            .filter(|m| Some(&m.key) != me.as_ref())
            .filter_map(|m| m.onion.map(|o| (m.name, o)))
            .collect())
    }
}

/// Splits an invitation into the onion address to reach and the token.
pub fn parse_invite(code: &str) -> Result<(String, String)> {
    let bad = || Error::Invalid("ce n'est pas une invitation Hush".into());
    let clean: String = code.trim().chars().filter(|c| !c.is_whitespace()).collect::<String>().to_lowercase();
    let mut parts = clean.strip_prefix("hush:").ok_or_else(bad)?.split(':');
    let (addr, token) = (parts.next().ok_or_else(bad)?, parts.next().ok_or_else(bad)?);
    let addr = addr.trim_end_matches(".onion");
    let b32 = |s: &str| s.bytes().all(|b| B32.contains(&b));
    if parts.next().is_some() || addr.len() != 56 || !b32(addr) || token.len() != 24 || !b32(token) {
        return Err(bad());
    }
    Ok((format!("{addr}.onion"), token.to_string()))
}

/// Asks another vault for news: sends our copy, takes back the merged one.
/// Returns what changed here (None if the other side had nothing new for us).
pub fn sync_with<S: Read + Write>(vault: &Mutex<Vault>, mut s: S, ask: Ask) -> Result<Option<Received>> {
    let (name, key, onion) = {
        let mut v = lock(vault)?;
        let id = v.identity()?;
        (id.name, id.key, v.my_onion())
    };
    let nonce = nonce();
    send(&mut s, &Msg::Hello { proto: PROTO, ask: ask.clone(), name, key: key.clone(), onion, nonce: nonce.clone() })?;
    let inv = match recv(&mut s)? {
        Msg::Welcome { investigation, key: theirs, nonce: their_nonce, sig, .. } => {
            if !verify_bytes(&theirs, &server_says(&nonce, investigation), &sig) {
                return Err(Error::Refused("l'autre coffre n'a pas prouvé qui il est".into()));
            }
            if theirs == key {
                return Err(Error::Refused("c'est ton propre coffre".into()));
            }
            if let Ask::Investigation(want) = ask {
                let members = lock(vault)?.investigation(want)?.members;
                if want != investigation || !members.iter().any(|m| m.key == theirs) {
                    return Err(Error::Refused("ce coffre n'est pas membre de l'enquête".into()));
                }
            }
            let sig = lock(vault)?.sign_bytes(&client_says(&their_nonce, investigation, &theirs))?;
            send(&mut s, &Msg::Proof { sig })?;
            investigation
        }
        _ => return Err(unexpected()),
    };
    match recv(&mut s)? {
        Msg::Admitted => {}
        _ => return Err(unexpected()),
    }
    let have = lock(vault)?.root.investigations.contains_key(&inv);
    if have {
        send_copy(vault, inv, &mut s)?;
    } else {
        send(&mut s, &Msg::Offer { size: 0, code: String::new() })?;
    }
    recv_copy(vault, inv, &mut s)
}

/// Answers a session started by another vault. Returns what changed here.
pub fn serve_peer<S: Read + Write>(vault: &Mutex<Vault>, mut s: S) -> Result<Option<Received>> {
    let Msg::Hello { proto, ask, name, key, onion, nonce: their_nonce } = recv(&mut s)? else {
        return Err(unexpected());
    };
    let checked = (|| {
        if proto != PROTO {
            return Err(Error::Refused("l'autre appareil a une autre version de Hush".into()));
        }
        let mut v = lock(vault)?;
        if !v.sync.enabled {
            return Err(Error::Refused("ce coffre ne synchronise pas par Tor".into()));
        }
        let inv = match &ask {
            Ask::Investigation(inv) => {
                let members = v.investigation(*inv).map(|t| t.members).unwrap_or_default();
                if !members.iter().any(|m| m.key == key) {
                    return Err(Error::Refused("tu n'es pas membre de cette enquête".into()));
                }
                *inv
            }
            Ask::Join(token) => {
                v.invited(token).ok_or_else(|| Error::Refused("invitation inconnue, déjà utilisée ou expirée".into()))?
            }
        };
        let mine = v.identity()?.key;
        let title = v.root.investigations[&inv].title.clone();
        Ok((inv, mine, title, v.sign_bytes(&server_says(&their_nonce, inv))?))
    })();
    let (inv, mine, title, sig) = match checked {
        Ok(x) => x,
        Err(e) => return refuse(&mut s, e),
    };
    let my_nonce = nonce();
    send(&mut s, &Msg::Welcome { investigation: inv, title, key: mine.clone(), nonce: my_nonce.clone(), sig })?;
    let Msg::Proof { sig } = recv(&mut s)? else {
        return Err(unexpected());
    };
    if !verify_bytes(&key, &client_says(&my_nonce, inv, &mine), &sig) {
        return refuse(&mut s, Error::Refused("l'autre coffre n'a pas prouvé qui il est".into()));
    }
    {
        let mut v = lock(vault)?;
        if let Ask::Join(token) = &ask {
            let h = token_hash(token);
            v.sync.invites.retain(|i| i.token_hash != h);
            v.store_sync()?;
        }
        let name = name.trim().chars().take(60).collect::<String>();
        v.admit(inv, Member { name, key, since: Utc::now(), onion })?;
    }
    send(&mut s, &Msg::Admitted)?;
    let got = recv_copy(vault, inv, &mut s)?;
    send_copy(vault, inv, &mut s)?;
    Ok(got)
}

// ── wire ────────────────────────────────────────────────────────────────────

fn lock(v: &Mutex<Vault>) -> Result<MutexGuard<'_, Vault>> {
    v.lock().map_err(|_| Error::Invalid("coffre indisponible".into()))
}

fn unexpected() -> Error {
    Error::Refused("l'autre appareil a répondu quelque chose d'inattendu".into())
}

fn refuse<S: Write, T>(s: &mut S, e: Error) -> Result<T> {
    let _ = send(s, &Msg::Refused { message: e.to_string() });
    Err(e)
}

fn send<S: Write>(s: &mut S, m: &Msg) -> Result<()> {
    let body = serde_json::to_vec(m)?;
    s.write_all(&(body.len() as u32).to_be_bytes())?;
    s.write_all(&body)?;
    s.flush()?;
    Ok(())
}

fn recv<S: Read>(s: &mut S) -> Result<Msg> {
    let mut len = [0u8; 4];
    s.read_exact(&mut len)?;
    let len = u32::from_be_bytes(len);
    if len > MAX_MESSAGE {
        return Err(unexpected());
    }
    let mut body = vec![0u8; len as usize];
    s.read_exact(&mut body)?;
    match serde_json::from_slice(&body).map_err(|_| unexpected())? {
        Msg::Refused { message } => Err(Error::Refused(message)),
        m => Ok(m),
    }
}

/// A file in the temporary folder, removed when dropped.
struct Temp(PathBuf);

impl Temp {
    fn new() -> Self {
        Temp(std::env::temp_dir().join(format!("hush-{}.tmp", hex(&crypto::random_bytes::<12>()))))
    }
}

impl Drop for Temp {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

fn send_copy<S: Write>(vault: &Mutex<Vault>, inv: Uuid, s: &mut S) -> Result<()> {
    let tmp = Temp::new();
    // the code is 100 random bits and Tor already encrypts: no need for a slow key derivation
    let code = lock(vault)?.share(inv, &tmp.0, KdfParams::insecure_fast())?;
    let size = fs::metadata(&tmp.0)?.len();
    send(s, &Msg::Offer { size, code })?;
    io::copy(&mut File::open(&tmp.0)?, s)?;
    s.flush()?;
    Ok(())
}

fn recv_copy<S: Read>(vault: &Mutex<Vault>, inv: Uuid, s: &mut S) -> Result<Option<Received>> {
    let Msg::Offer { size, code } = recv(s)? else {
        return Err(unexpected());
    };
    if size == 0 {
        return Ok(None);
    }
    let tmp = Temp::new();
    let copied = io::copy(&mut s.take(size), &mut File::create(&tmp.0)?)?;
    if copied != size {
        return Err(Error::Refused("la connexion a été coupée pendant l'envoi".into()));
    }
    let got = lock(vault)?.receive_only(&tmp.0, &code, Some(inv))?;
    Ok(got.into_iter().next())
}

// ── small helpers ───────────────────────────────────────────────────────────

fn nonce() -> String {
    hex(&crypto::random_bytes::<32>())
}

fn server_says(client_nonce: &str, inv: Uuid) -> Vec<u8> {
    crypto::sha256(format!("hush-sync-1/serveur\n{client_nonce}\n{inv}").as_bytes()).to_vec()
}

fn client_says(server_nonce: &str, inv: Uuid, server_key: &str) -> Vec<u8> {
    crypto::sha256(format!("hush-sync-1/client\n{server_nonce}\n{inv}\n{server_key}").as_bytes()).to_vec()
}

fn token_hash(token: &str) -> String {
    hex(&crypto::sha256(format!("hush-invitation\n{token}").as_bytes()))
}

fn base32(bytes: &[u8]) -> String {
    let mut out = String::new();
    let (mut acc, mut bits) = (0u32, 0);
    for b in bytes {
        acc = (acc << 8) | *b as u32;
        bits += 8;
        while bits >= 5 {
            bits -= 5;
            out.push(B32[((acc >> bits) & 31) as usize] as char);
        }
    }
    if bits > 0 {
        out.push(B32[((acc << (5 - bits)) & 31) as usize] as char);
    }
    out
}
