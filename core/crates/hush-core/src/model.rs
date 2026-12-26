//! The objects stored in a `.hush` file (FORMAT.md §4).

use std::collections::BTreeMap;

use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};
use uuid::Uuid;

use crate::id::Id;

pub mod kind {
    pub const CHUNK: u8 = 1;
    pub const FILE: u8 = 2;
    pub const ITEM: u8 = 3;
    pub const TREE: u8 = 4;
    pub const VERSION: u8 = 5;
    pub const ROOT: u8 = 6;
    pub const KEYRING: u8 = 7;
    pub const IDENTITY: u8 = 8;
    pub const SYNC: u8 = 9;
    /// The signed decisions of an investigation: admissions, roles, exclusions…
    pub const LOG: u8 = 10;
    /// Part of an account, as a past version kept it: sealed with a key the file does not hold.
    pub const ACCOUNT: u8 = 11;
    /// What the members of an investigation show of themselves (vault/card.rs).
    pub const CARDS: u8 = 12;
}

/// The fields of a stored object that this version of Hush does not know: a newer one wrote them.
/// They are kept, merged and signed like the others (`unknown.rs`).
pub type Extra = Map<String, Value>;

/// A stored file: its pieces of at most 1 MiB.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FileObj {
    pub size: u64,
    pub chunks: Vec<Id>,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ItemKind {
    Folder,
    Image,
    File,
    Text,
    Link,
    Entity,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct FileRef {
    pub id: Id,
    pub name: String,
    pub mime: String,
    pub size: u64,
    /// The plain SHA-256 of the content: the evidence fingerprint, checkable by anyone.
    pub sha256: String,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Place {
    pub lat: f64,
    pub lon: f64,
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub label: String,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

/// One element of an investigation. Its `uuid` stays the same across versions.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Item {
    pub uuid: Uuid,
    pub kind: ItemKind,
    pub title: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub text: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub url: Option<String>,
    /// For an entity: domain, ip, email, username, phone, place, crypto…
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub entity_type: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub file: Option<FileRef>,
    /// The folder item it sits in.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub folder: Option<Uuid>,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub tags: Vec<String>,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub starred: bool,
    /// Where it comes from: a URL, a device, a person.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub source: Option<String>,
    /// When the thing happened (for the timeline), not when it was added.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub date: Option<DateTime<Utc>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub place: Option<Place>,
    /// The card's colour on the graph: blue, violet, green, amber, red, grey.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub color: Option<String>,
    /// How many details come before the link on the card. None: it comes after them all.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub url_at: Option<u32>,
    /// The image shown in the place of its icon: another item of the project. Gone or in the trash: the icon.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub photo: Option<Uuid>,
    /// Free details, in the order chosen: « Telegram → @x », « Pays → FR ».
    /// One value per name; merged name by name when two members change different ones.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub fields: Vec<Field>,
    pub created: DateTime<Utc>,
    pub added_by: String,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

/// A free detail of an item: a name chosen by the user and its value.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Field {
    pub name: String,
    pub value: String,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

impl Field {
    pub fn new(name: impl Into<String>, value: impl Into<String>) -> Self {
        Self { name: name.into(), value: value.into(), extra: Extra::new() }
    }
}

impl Item {
    /// The value of a field, by name (case ignored).
    pub fn field(&self, name: &str) -> Option<&str> {
        self.fields.iter().find(|f| f.name.eq_ignore_ascii_case(name)).map(|f| f.value.as_str())
    }
}

/// Keeps one field per name (the last one wins, at the first one's place), trims, drops empty ones.
pub fn clean_fields(fields: Vec<Field>) -> Vec<Field> {
    let mut out: Vec<Field> = Vec::new();
    for f in fields {
        let (name, value) = (f.name.trim().to_string(), f.value.trim().to_string());
        if name.is_empty() || value.is_empty() {
            continue;
        }
        match out.iter_mut().find(|o| o.name.eq_ignore_ascii_case(&name)) {
            Some(o) => {
                o.value = value;
                o.extra.extend(f.extra);
            }
            None => out.push(Field { name, value, extra: f.extra }),
        }
    }
    out
}

/// An arrow of the graph.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Link {
    pub from: Uuid,
    pub to: Uuid,
    #[serde(default)]
    pub label: String,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Status {
    Open,
    Paused,
    Closed,
}

impl Status {
    pub fn label(&self) -> &'static str {
        match self {
            Status::Open => "en cours",
            Status::Paused => "en pause",
            Status::Closed => "close",
        }
    }
}

/// An investigation at one moment.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Tree {
    pub uuid: Uuid,
    pub title: String,
    pub status: Status,
    #[serde(default)]
    pub summary: String,
    #[serde(default)]
    pub tags: Vec<String>,
    pub created: DateTime<Utc>,
    /// item uuid → item object
    pub items: BTreeMap<Uuid, Id>,
    /// Deleted items, recoverable until the history clean-up.
    #[serde(default)]
    pub trash: BTreeMap<Uuid, Id>,
    #[serde(default)]
    pub links: Vec<Link>,
    /// Where each card sits on the graph.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub layout: BTreeMap<Uuid, Point>,
    /// The drawing board: element id → element, as the app draws it. The core keeps each element
    /// whole and merges them one by one; it never reads inside.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub board: BTreeMap<String, serde_json::Value>,
    /// Items changed on both sides of a merge, waiting for someone to choose.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub conflicts: Vec<Conflict>,
    /// Everyone who has written in this investigation, with their public key.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub members: Vec<Member>,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

/// Someone who has written in an investigation: a chosen name and the key that signs their versions.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Member {
    pub name: String,
    /// Ed25519 public key, hex.
    pub key: String,
    pub since: DateTime<Utc>,
    /// Where their vault answers over Tor, when they sync that way.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub onion: Option<String>,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

/// Syncing over Tor, for this vault only: never in a share, never synced.
#[derive(Clone, Default, Serialize, Deserialize)]
pub struct SyncState {
    pub enabled: bool,
    /// The onion service's Ed25519 secret, base64: the `.onion` address is its public key.
    pub onion_secret: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub address: Option<String>,
    /// One-time invitations of the first versions; turned into links when the vault opens.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub invites: Vec<Invite>,
    /// Invitation links this vault made, and guards: only it admits people through them.
    #[serde(default)]
    pub links: Vec<InviteLink>,
    /// People waiting at a link's door.
    #[serde(default)]
    pub requests: Vec<JoinRequest>,
    #[serde(default)]
    pub alerts: Vec<Alert>,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

/// A one-time invitation of the first versions. Only the token's hash is kept.
#[derive(Clone, Serialize, Deserialize)]
pub struct Invite {
    pub investigation: Uuid,
    pub token_hash: String,
    pub expires: DateTime<Utc>,
}

/// What someone has the right to do in an investigation, from least to most.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Role {
    /// Reads, syncs to receive, leaves.
    Reader,
    /// Also writes, makes checkpoints, settles conflicts.
    Writer,
    /// Also invites readers and writers, changes their role, excludes them, renames the investigation.
    Admin,
    /// One person: everything, names admins, hands the investigation over.
    Owner,
}

impl Role {
    pub fn label(&self) -> &'static str {
        match self {
            Role::Reader => "lecteur",
            Role::Writer => "rédacteur",
            Role::Admin => "admin",
            Role::Owner => "propriétaire",
        }
    }
}

/// A seat in the first decision of an investigation.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Seat {
    pub key: String,
    pub name: String,
    pub role: Role,
}

/// What a decision does.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "op", rename_all = "snake_case")]
pub enum Act {
    /// The first decision: who is there, with which role. Written by the owner.
    Genesis { members: Vec<Seat> },
    /// Someone comes in, through a link or by hand.
    Admit {
        key: String,
        name: String,
        role: Role,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        link: Option<String>,
    },
    SetRole { key: String, role: Role },
    Exclude { key: String },
    /// The signer leaves.
    Leave,
    /// The owner hands the investigation over; they become admin.
    Transfer { key: String },
    /// A second admin agrees with an exclusion waiting for one.
    Approve { decision: String },
    Policy { two_admins: bool },
    /// Who may claim the investigation if the owner disappears, and after how many days.
    Successor {
        #[serde(default, skip_serializing_if = "Option::is_none")]
        key: Option<String>,
        days: u32,
    },
    /// The owner is still there.
    Alive,
    /// The successor claims the investigation.
    Claim,
    /// The signer now signs with `new` (a key of its own for this investigation). `proof`: `new`'s
    /// signature of the change, so nobody moves a role to a key they do not hold.
    Rekey { new: String, proof: String },
}

/// A signed decision about who is in an investigation. Every copy checks it and replays them all.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(try_from = "RawDecision", into = "RawDecision")]
pub struct Decision {
    pub investigation: Uuid,
    /// The decisions the signer knew of (their ids), as Git parents: the order does not rest on clocks.
    pub prev: Vec<String>,
    /// Public key, hex.
    pub signer: String,
    pub date: DateTime<Utc>,
    pub act: Act,
    /// Ed25519 signature of the id, base64.
    pub sig: String,
    /// The act as it was written, when it says more than this version understands: the signature
    /// covers all of it, so it is kept whole.
    pub raw_act: Option<Value>,
    /// Fields of a newer version of Hush, kept as they are.
    pub extra: Extra,
}

/// A decision as it is stored.
#[derive(Clone, Serialize, Deserialize)]
struct RawDecision {
    investigation: Uuid,
    prev: Vec<String>,
    signer: String,
    date: DateTime<Utc>,
    act: Value,
    sig: String,
    #[serde(flatten)]
    extra: Extra,
}

impl TryFrom<RawDecision> for Decision {
    type Error = serde_json::Error;

    fn try_from(r: RawDecision) -> Result<Self, serde_json::Error> {
        let act: Act = serde_json::from_value(r.act.clone())?;
        let raw_act = if serde_json::to_value(&act)? == r.act { None } else { Some(r.act) };
        Ok(Self { investigation: r.investigation, prev: r.prev, signer: r.signer, date: r.date, act, sig: r.sig, raw_act, extra: r.extra })
    }
}

impl From<Decision> for RawDecision {
    fn from(d: Decision) -> Self {
        let act = d.raw_act.unwrap_or_else(|| serde_json::to_value(&d.act).expect("an act is always JSON"));
        Self { investigation: d.investigation, prev: d.prev, signer: d.signer, date: d.date, act, sig: d.sig, extra: d.extra }
    }
}

/// A password on a link: Argon2id of it, with its salt (base64).
#[derive(Clone, Serialize, Deserialize)]
pub struct LinkPassword {
    pub salt: String,
    pub hash: String,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

/// An invitation link into an investigation. Its settings live only in the vault that made it.
#[derive(Clone, Serialize, Deserialize)]
pub struct InviteLink {
    pub id: String,
    pub investigation: Uuid,
    /// Only the token's hash is needed to recognise it.
    pub token_hash: String,
    /// The whole link, to copy it again (none for invitations of the first versions).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub code: Option<String>,
    pub name: String,
    pub role: Role,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub password: Option<LinkPassword>,
    pub max_uses: u32,
    pub uses: u32,
    pub expires: DateTime<Utc>,
    #[serde(default)]
    pub waiting_room: bool,
    /// Wrong passwords in a row.
    #[serde(default)]
    pub failed: u32,
    #[serde(default)]
    pub locked: bool,
    #[serde(default)]
    pub revoked: bool,
    pub created: DateTime<Utc>,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

/// Someone who came through a link with a waiting room.
#[derive(Clone, Serialize, Deserialize)]
pub struct JoinRequest {
    pub link: String,
    pub investigation: Uuid,
    pub key: String,
    pub name: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub onion: Option<String>,
    pub at: DateTime<Utc>,
    #[serde(default)]
    pub accepted: bool,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

/// Something the guard of a link should know.
#[derive(Clone, Serialize, Deserialize)]
pub struct Alert {
    pub at: DateTime<Utc>,
    pub investigation: Uuid,
    pub message: String,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

/// Who writes in a vault, as versions before accounts were apart kept it in the file.
#[derive(Clone, Serialize, Deserialize)]
pub struct Identity {
    pub name: String,
    /// Ed25519 secret key, base64.
    pub secret: String,
    pub created: DateTime<Utc>,
    /// A small picture (base64), shown in this vault only: the same one everywhere would tell
    /// members of two investigations that they deal with the same person.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub photo: Option<String>,
    /// The recovery key was written down.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub key_noted: bool,
    /// One face per investigation: its own key and Tor address.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub personas: Vec<Persona>,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

/// This vault's face in one investigation: its own signing key and its own Tor address, so that
/// members of two investigations cannot tell they deal with the same person, nor follow when
/// they are online from one to the other.
#[derive(Clone, Serialize, Deserialize)]
pub struct Persona {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub investigation: Option<Uuid>,
    /// While joining through a link, before the investigation is known: the link's token hash.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub token_hash: Option<String>,
    /// Ed25519 secret key, base64.
    pub secret: String,
    /// The onion service's Ed25519 seed, base64.
    pub onion_secret: String,
    /// A name for this investigation only (the vault's name otherwise).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub name: Option<String>,
    /// Replaces the vault's own key in an investigation shared before: its members knew that key,
    /// and may still knock at the vault's address.
    #[serde(default)]
    pub legacy: bool,
    /// Computed from the account's key: nothing to back up.
    #[serde(default)]
    pub derived: bool,
    pub created: DateTime<Utc>,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

/// One item that two people changed in the same place. The tree keeps `ours`
/// until someone picks; `theirs` is the other version, ready to take.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Conflict {
    pub item: Uuid,
    pub ours: Id,
    pub theirs: Id,
    /// Who wrote the other version.
    pub theirs_author: String,
    /// The fields both sides changed: title, text, url…
    pub fields: Vec<String>,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Point {
    pub x: f64,
    pub y: f64,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum VersionKind {
    Auto,
    Checkpoint,
    Restore,
    Merge,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Action {
    pub op: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub item: Option<Uuid>,
    #[serde(default)]
    pub detail: String,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

/// The equivalent of a commit, for one investigation.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Version {
    pub investigation: Uuid,
    pub tree: Id,
    pub parents: Vec<Id>,
    pub author: String,
    pub date: DateTime<Utc>,
    pub kind: VersionKind,
    #[serde(default)]
    pub message: String,
    #[serde(default)]
    pub actions: Vec<Action>,
    /// SHA-256 of what the version says, independent of how the file encodes it (hex).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub digest: Option<String>,
    /// The author's public key (hex) and their Ed25519 signature of `digest` (base64).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub signer: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub signature: Option<String>,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct InvRef {
    pub head: Id,
    pub title: String,
    pub status: Status,
    /// Milestones (tags): name → version.
    #[serde(default)]
    pub tags: BTreeMap<String, Id>,
    /// The signed decisions (a `Vec<Decision>`, kind LOG, sealed with the investigation's key).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub log: Option<Id>,
    /// Manual mode: what is sent, what is ready to send, what waits to be taken in (none: automatic).
    /// For this vault only: never in a share.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub lines: Option<Lines>,
    /// Someone's own copy of an investigation they are not in: where it comes from.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub copy_of: Option<CopyOf>,
    /// The members' names and pictures (vault/card.rs). For this vault only: they travel by sync.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub cards: Option<Id>,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

/// Where a copy comes from. Its first versions are those of the original, still signed there.
#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct CopyOf {
    /// The original, then what it was itself a copy of, and so on.
    pub origins: Vec<Uuid>,
    /// What each of them has already taken from this copy.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub merged: BTreeMap<Uuid, Taken>,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Taken {
    /// The version of the copy that was merged.
    pub version: Id,
    pub at: DateTime<Utc>,
}

/// The marks of manual mode. `head` is the draft; it holds `ready`, which holds `published`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Lines {
    /// The only version other members are given.
    pub published: Id,
    /// The last one validated on this side.
    pub ready: Id,
    /// What members sent, not taken in yet.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub inbox: Vec<Id>,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Settings {
    pub auto_lock_minutes: u32,
    pub keep_auto_versions_days: u32,
    /// Ask for a strong password: refuse weak ones.
    #[serde(default = "yes")]
    pub strict_passwords: bool,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

fn yes() -> bool {
    true
}

impl Default for Settings {
    fn default() -> Self {
        Self { auto_lock_minutes: 10, keep_auto_versions_days: 90, strict_passwords: true, extra: Extra::new() }
    }
}

/// The vault at one moment: its investigations and where their keys are.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Root {
    pub name: String,
    pub created: DateTime<Utc>,
    pub settings: Settings,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub keyring: Option<Id>,
    pub investigations: BTreeMap<Uuid, InvRef>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub parent: Option<Id>,
    /// Accounts that a past version kept here, sealed. They move to the device when the vault opens.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub accounts: Vec<AccountRef>,
    /// The identity, as older versions wrote it: in the clear. Moved the same way.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub identity: Option<Id>,
    /// The same for the Tor settings and the invitations.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub sync: Option<Id>,
    /// In a backup only: the place its owner has in each investigation.
    #[serde(default, skip_serializing_if = "BTreeMap::is_empty")]
    pub places: BTreeMap<Uuid, KeptPlace>,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

/// The keys someone has in an investigation, as a backup keeps them.
#[derive(Clone, PartialEq, Serialize, Deserialize)]
pub struct KeptPlace {
    /// Ed25519 secret key, base64.
    pub secret: String,
    /// The seed of their Tor address there, base64, if they had one.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub onion_secret: Option<String>,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

impl std::fmt::Debug for KeptPlace {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("KeptPlace(…)")
    }
}

/// Where an account is in the file.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct AccountRef {
    /// Says which key opens it, nothing about whose it is.
    pub id: String,
    pub identity: Id,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub sync: Option<Id>,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

/// One key of an investigation (a new epoch when a member is removed).
#[derive(Clone, Serialize, Deserialize)]
pub struct KeyEntry {
    pub epoch: u32,
    pub key: String,
    /// Fields of a newer version of Hush, kept as they are.
    #[serde(flatten)]
    pub extra: Extra,
}

pub type Keyring = BTreeMap<Uuid, Vec<KeyEntry>>;
