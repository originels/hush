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
use chrono::{DateTime, Duration, Utc};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use super::share::Received;
use super::sign::verify_bytes;
use super::{Vault, B64};
use crate::crypto::{self, Credentials, KdfParams};
use crate::error::{Error, Result};
use crate::id::hex;
use crate::model::*;

const PROTO: u32 = 2;
/// A link is valid this long by default.
const LINK_DAYS: u32 = 7;
/// Wrong passwords in a row before a link locks.
const MAX_FAILED: u32 = 5;
const MAX_MESSAGE: u32 = 1 << 20;
/// Lower-case base32, as in onion addresses.
const B32: &[u8; 32] = b"abcdefghijklmnopqrstuvwxyz234567";
/// What every refusal of a link says, whatever the reason: a stranger learns nothing.
const LINK_INVALID: &str = "Ce lien n'est plus valable";
/// Argon2id for link passwords: a guess costs something, the guard does not wait long.
const LINK_KDF: KdfParams = KdfParams { mem_kib: 19 * 1024, passes: 2, lanes: 1 };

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
    /// The token of an invitation link.
    Join(String),
}

/// How a new link works. The defaults: one person, a week, as a writer.
#[derive(Debug, Clone, Deserialize)]
#[serde(default)]
pub struct LinkOptions {
    pub name: String,
    pub role: Role,
    pub password: Option<String>,
    pub max_uses: u32,
    pub days: u32,
    /// People who come through it wait until someone lets them in.
    pub waiting_room: bool,
}

impl Default for LinkOptions {
    fn default() -> Self {
        Self { name: "Invitation".into(), role: Role::Writer, password: None, max_uses: 1, days: LINK_DAYS, waiting_room: false }
    }
}

/// A link as the app shows it (never its password).
#[derive(Debug, Clone, Serialize)]
pub struct LinkInfo {
    pub id: String,
    pub investigation: Uuid,
    pub name: String,
    pub role: Role,
    pub code: Option<String>,
    pub has_password: bool,
    pub max_uses: u32,
    pub uses: u32,
    pub expires: DateTime<Utc>,
    pub waiting_room: bool,
    pub locked: bool,
    pub revoked: bool,
    /// Can still let someone in.
    pub valid: bool,
}

#[derive(Serialize, Deserialize)]
#[serde(tag = "t", rename_all = "snake_case")]
enum Msg {
    Hello {
        proto: u32,
        ask: Ask,
        name: String,
        key: String,
        onion: Option<String>,
        nonce: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        password: Option<String>,
    },
    /// No title: nothing about the investigation is said before the other side has proved who it is.
    Welcome { investigation: Uuid, key: String, nonce: String, sig: String },
    Proof { sig: String },
    Admitted,
    /// The link has a waiting room: come back once someone has let you in.
    Waiting { message: String },
    /// A copy of the investigation follows: `size` bytes, opened with `code`. Size 0: no copy.
    Offer { size: u64, code: String },
    Refused { message: String },
}

impl InviteLink {
    fn valid(&self, now: DateTime<Utc>) -> bool {
        !self.revoked && !self.locked && self.expires > now && self.uses < self.max_uses
    }

    fn info(&self, now: DateTime<Utc>) -> LinkInfo {
        LinkInfo {
            id: self.id.clone(),
            investigation: self.investigation,
            name: self.name.clone(),
            role: self.role,
            code: self.code.clone(),
            has_password: self.password.is_some(),
            max_uses: self.max_uses,
            uses: self.uses,
            expires: self.expires,
            waiting_room: self.waiting_room,
            locked: self.locked,
            revoked: self.revoked,
            valid: self.valid(now),
        }
    }
}

impl Vault {
    pub(super) fn load_sync(&mut self) -> Result<()> {
        if let Some(id) = self.root.sync {
            self.sync = self.get_json(id, kind::SYNC)?;
        }
        // invitations of the first versions become one-person links
        for i in std::mem::take(&mut self.sync.invites) {
            self.sync.links.push(InviteLink {
                id: hex(&crypto::random_bytes::<8>()),
                investigation: i.investigation,
                token_hash: i.token_hash,
                code: None,
                name: "Invitation".into(),
                role: Role::Writer,
                password: None,
                max_uses: 1,
                uses: 0,
                expires: i.expires,
                waiting_room: false,
                failed: 0,
                locked: false,
                revoked: false,
                created: Utc::now(),
            });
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

    /// A link for one person, as a writer, valid a week: `hush:<onion address>:<secret>`.
    pub fn invite(&mut self, inv: Uuid) -> Result<String> {
        let id = self.create_link(inv, LinkOptions::default())?;
        Ok(self.sync.links.iter().find(|l| l.id == id).and_then(|l| l.code.clone()).unwrap_or_default())
    }

    /// A new invitation link. Admins invite readers and writers; the owner also invites admins.
    /// Returns the link's id; its code is in [`Vault::links`].
    pub fn create_link(&mut self, inv: Uuid, o: LinkOptions) -> Result<String> {
        if !self.root.investigations.contains_key(&inv) {
            return Err(Error::NotFound("enquête".into()));
        }
        if o.role == Role::Owner {
            return Err(Error::Invalid("on ne devient pas propriétaire par un lien".into()));
        }
        self.require(inv, if o.role == Role::Admin { Role::Owner } else { Role::Admin })?;
        if o.max_uses == 0 || o.days == 0 {
            return Err(Error::Invalid("un lien sert au moins une fois, au moins un jour".into()));
        }
        let address = self
            .my_onion()
            .ok_or_else(|| Error::Invalid("active la synchronisation par Tor pour inviter quelqu'un".into()))?;
        let token = base32(&crypto::random_bytes::<15>());
        let password = match o.password.as_deref().map(str::trim).filter(|p| !p.is_empty()) {
            Some(p) => {
                let salt = crypto::random_bytes::<32>();
                Some(LinkPassword { salt: B64.encode(salt), hash: B64.encode(*link_hash(p, &salt)?) })
            }
            None => None,
        };
        let now = self.now();
        let id = hex(&crypto::random_bytes::<8>());
        let name = o.name.trim().chars().take(60).collect::<String>();
        self.sync.links.push(InviteLink {
            id: id.clone(),
            investigation: inv,
            token_hash: token_hash(&token),
            code: Some(format!("hush:{}:{token}", address.trim_end_matches(".onion"))),
            name: if name.is_empty() { "Invitation".into() } else { name },
            role: o.role,
            password,
            max_uses: o.max_uses,
            uses: 0,
            expires: now + Duration::days(o.days as i64),
            waiting_room: o.waiting_room,
            failed: 0,
            locked: false,
            revoked: false,
            created: now,
        });
        self.store_sync()?;
        Ok(id)
    }

    /// The links this vault made for an investigation.
    pub fn links(&self, inv: Uuid) -> Vec<LinkInfo> {
        let now = self.now();
        self.sync.links.iter().filter(|l| l.investigation == inv).map(|l| l.info(now)).collect()
    }

    fn link_mut(&mut self, id: &str) -> Result<&mut InviteLink> {
        self.sync.links.iter_mut().find(|l| l.id == id).ok_or_else(|| Error::NotFound("lien".into()))
    }

    /// Nobody gets in through this link anymore.
    pub fn revoke_link(&mut self, id: &str) -> Result<()> {
        self.link_mut(id)?.revoked = true;
        self.sync.requests.retain(|r| r.link != id);
        self.store_sync()
    }

    /// Opens a link locked after too many wrong passwords.
    pub fn unlock_link(&mut self, id: &str) -> Result<()> {
        let l = self.link_mut(id)?;
        l.locked = false;
        l.failed = 0;
        self.store_sync()
    }

    /// People waiting at the door of this investigation's links.
    pub fn requests(&self, inv: Uuid) -> Vec<JoinRequest> {
        self.sync.requests.iter().filter(|r| r.investigation == inv && !r.accepted).cloned().collect()
    }

    /// Lets someone in from the waiting room: they get the investigation at their next try.
    pub fn accept_request(&mut self, link: &str, key: &str) -> Result<()> {
        let r = self
            .sync
            .requests
            .iter()
            .find(|r| r.link == link && r.key == key && !r.accepted)
            .cloned()
            .ok_or_else(|| Error::NotFound("demande".into()))?;
        let l = self.sync.links.iter().find(|l| l.id == link).cloned().ok_or_else(|| Error::NotFound("lien".into()))?;
        if !l.valid(self.now()) {
            return Err(Error::Refused(LINK_INVALID.into()));
        }
        self.decide(r.investigation, Act::Admit { key: r.key.clone(), name: r.name.clone(), role: l.role, link: Some(l.id.clone()) })?;
        self.link_mut(link)?.uses += 1;
        self.sync.requests.retain(|x| !(x.link == link && x.key == key));
        self.store_sync()?;
        self.admit(r.investigation, Member { name: r.name, key: r.key, since: Utc::now(), onion: r.onion })
    }

    /// Sends someone away from the waiting room.
    pub fn refuse_request(&mut self, link: &str, key: &str) -> Result<()> {
        self.sync.requests.retain(|x| !(x.link == link && x.key == key));
        self.store_sync()
    }

    /// What happened at the links (locked after wrong passwords…).
    pub fn alerts(&self) -> Vec<Alert> {
        self.sync.alerts.clone()
    }

    pub fn clear_alerts(&mut self) -> Result<()> {
        self.sync.alerts.clear();
        self.store_sync()
    }

    /// Checks a link before saying anything about the investigation. `key`: who claims to come.
    fn check_link(&mut self, token: &str, key: &str, password: Option<&str>) -> Result<(InviteLink, bool)> {
        let h = token_hash(token);
        let now = self.now();
        let link = self.sync.links.iter().find(|l| l.token_hash == h).cloned().ok_or_else(|| Error::Refused(LINK_INVALID.into()))?;
        if link.revoked || !self.root.investigations.contains_key(&link.investigation) {
            return Err(Error::Refused(LINK_INVALID.into()));
        }
        // already in (let in from the waiting room, or coming back): the link is not used again
        if self.governance(link.investigation)?.role(key).is_some() {
            return Ok((link, true));
        }
        if !link.valid(now) {
            return Err(Error::Refused(LINK_INVALID.into()));
        }
        if let Some(p) = &link.password {
            let salt: [u8; 32] = B64.decode(&p.salt).ok().and_then(|s| s.try_into().ok()).ok_or_else(|| Error::Corrupt("lien".into()))?;
            let good = match password {
                Some(given) => B64.encode(*link_hash(given.trim(), &salt)?) == p.hash,
                None => false,
            };
            let l = self.link_mut(&link.id)?;
            if !good {
                l.failed += 1;
                let locked = l.failed >= MAX_FAILED;
                if locked {
                    l.locked = true;
                    let (inv, name) = (l.investigation, l.name.clone());
                    self.sync.alerts.push(Alert {
                        at: now,
                        investigation: inv,
                        message: format!("Le lien « {name} » est bloqué : {MAX_FAILED} mots de passe faux de suite."),
                    });
                }
                self.store_sync()?;
                return Err(Error::Refused(if locked { LINK_INVALID.into() } else { "mot de passe incorrect".into() }));
            }
            if l.failed > 0 {
                l.failed = 0;
                self.store_sync()?;
            }
        }
        // the guard must still have the right to let people in with this role
        let need = if link.role == Role::Admin { Role::Owner } else { Role::Admin };
        let me = self.my_key();
        if !self.governance(link.investigation)?.can(me.as_deref(), need) {
            return Err(Error::Refused(LINK_INVALID.into()));
        }
        Ok((link, false))
    }

    /// Someone proved who they are at a link: let them in, or into the waiting room.
    fn enter(&mut self, link: &InviteLink, m: Member) -> Result<bool> {
        if link.waiting_room {
            if !self.sync.requests.iter().any(|r| r.link == link.id && r.key == m.key) {
                self.sync.requests.push(JoinRequest {
                    link: link.id.clone(),
                    investigation: link.investigation,
                    key: m.key,
                    name: m.name,
                    onion: m.onion,
                    at: Utc::now(),
                    accepted: false,
                });
                self.store_sync()?;
            }
            return Ok(false);
        }
        self.decide(link.investigation, Act::Admit { key: m.key.clone(), name: m.name.clone(), role: link.role, link: Some(link.id.clone()) })?;
        self.link_mut(&link.id)?.uses += 1;
        self.store_sync()?;
        self.admit(link.investigation, m)?;
        Ok(true)
    }

    /// Adds someone to an investigation's members, or updates their address.
    fn admit(&mut self, inv: Uuid, m: Member) -> Result<()> {
        // the members' directory is in the versions: only someone who writes updates it
        let me = self.my_key();
        if !self.governance(inv)?.can(me.as_deref(), Role::Writer) {
            return Ok(());
        }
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

    /// Other members of an investigation, still in it, that can be reached over Tor: (name, address).
    pub fn peers(&mut self, inv: Uuid) -> Result<Vec<(String, String)>> {
        let me = self.my_key();
        let g = self.governance(inv)?;
        let tree = self.investigation(inv)?;
        Ok(tree
            .members
            .into_iter()
            .filter(|m| Some(&m.key) != me.as_ref() && g.can(Some(&m.key), Role::Reader))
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
pub fn sync_with<S: Read + Write>(vault: &Mutex<Vault>, s: S, ask: Ask) -> Result<Option<Received>> {
    sync_with_password(vault, s, ask, None)
}

/// The same, with the password of a link that has one.
pub fn sync_with_password<S: Read + Write>(
    vault: &Mutex<Vault>,
    mut s: S,
    ask: Ask,
    password: Option<String>,
) -> Result<Option<Received>> {
    let (name, key, onion) = {
        let mut v = lock(vault)?;
        let id = v.identity()?;
        if let Ask::Investigation(inv) = ask {
            // an investigation this vault does not have: the other side will say no
            if v.root.investigations.contains_key(&inv) {
                if v.my_role(inv)?.is_none() && !v.governance(inv)?.open {
                    return Err(Error::Refused("tu ne fais plus partie de cette enquête".into()));
                }
                v.keep_alive(inv)?;
            }
        }
        (id.name, id.key, v.my_onion())
    };
    let nonce = nonce();
    send(&mut s, &Msg::Hello { proto: PROTO, ask: ask.clone(), name, key: key.clone(), onion, nonce: nonce.clone(), password })?;
    let inv = match recv(&mut s)? {
        Msg::Welcome { investigation, key: theirs, nonce: their_nonce, sig } => {
            if !verify_bytes(&theirs, &server_says(&nonce, investigation), &sig) {
                return Err(Error::Refused("l'autre coffre n'a pas prouvé qui il est".into()));
            }
            if theirs == key {
                return Err(Error::Refused("c'est ton propre coffre".into()));
            }
            if let Ask::Investigation(want) = ask {
                let g = lock(vault)?.governance(want)?;
                if want != investigation || !g.can(Some(&theirs), Role::Reader) {
                    return Err(Error::Refused("ce coffre ne fait pas partie de l'enquête".into()));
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
        Msg::Waiting { message } => return Err(Error::Waiting(message)),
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
    let Msg::Hello { proto, ask, name, key, onion, nonce: their_nonce, password } = recv(&mut s)? else {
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
        let (inv, link) = match &ask {
            Ask::Investigation(inv) => {
                let known = v.root.investigations.contains_key(inv);
                if !known || !v.governance(*inv)?.can(Some(&key), Role::Reader) {
                    return Err(Error::Refused("tu ne fais pas partie de cette enquête".into()));
                }
                if v.my_role(*inv)?.is_none() && !v.governance(*inv)?.open {
                    return Err(Error::Refused("ce coffre ne fait plus partie de cette enquête".into()));
                }
                v.keep_alive(*inv)?;
                (*inv, None)
            }
            Ask::Join(token) => {
                let (link, member) = v.check_link(token, &key, password.as_deref())?;
                (link.investigation, if member { None } else { Some(link) })
            }
        };
        let mine = v.identity()?.key;
        Ok((inv, link, mine, v.sign_bytes(&server_says(&their_nonce, inv))?))
    })();
    let (inv, link, mine, sig) = match checked {
        Ok(x) => x,
        Err(e) => return refuse(&mut s, e),
    };
    let my_nonce = nonce();
    send(&mut s, &Msg::Welcome { investigation: inv, key: mine.clone(), nonce: my_nonce.clone(), sig })?;
    let Msg::Proof { sig } = recv(&mut s)? else {
        return Err(unexpected());
    };
    if !verify_bytes(&key, &client_says(&my_nonce, inv, &mine), &sig) {
        return refuse(&mut s, Error::Refused("l'autre coffre n'a pas prouvé qui il est".into()));
    }
    let name = name.trim().chars().take(60).collect::<String>();
    let member = Member { name, key, since: Utc::now(), onion };
    let entered = {
        let mut v = lock(vault)?;
        match &link {
            Some(l) => v.enter(l, member),
            None => v.admit(inv, member).map(|_| true),
        }
    };
    match entered {
        Ok(true) => {}
        Ok(false) => {
            send(&mut s, &Msg::Waiting { message: "Ta demande attend qu'un admin de l'enquête te laisse entrer.".into() })?;
            return Ok(None);
        }
        Err(e) => return refuse(&mut s, e),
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

fn link_hash(password: &str, salt: &[u8; 32]) -> Result<crypto::Key> {
    crypto::derive_kek(&Credentials::password(password), LINK_KDF, salt)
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
