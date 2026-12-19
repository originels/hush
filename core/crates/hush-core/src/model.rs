//! The objects stored in a `.hush` file (FORMAT.md §4).

use std::collections::BTreeMap;

use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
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
}

/// A stored file: its pieces of at most 1 MiB.
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct FileObj {
    pub size: u64,
    pub chunks: Vec<Id>,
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
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Place {
    pub lat: f64,
    pub lon: f64,
    #[serde(default, skip_serializing_if = "String::is_empty")]
    pub label: String,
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
    pub created: DateTime<Utc>,
    pub added_by: String,
}

/// An arrow of the graph.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Link {
    pub from: Uuid,
    pub to: Uuid,
    #[serde(default)]
    pub label: String,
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
    /// Items changed on both sides of a merge, waiting for someone to choose.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub conflicts: Vec<Conflict>,
    /// Everyone who has written in this investigation, with their public key.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub members: Vec<Member>,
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
}

/// Syncing over Tor, for this vault only: never in a share, never synced.
#[derive(Clone, Default, Serialize, Deserialize)]
pub struct SyncState {
    pub enabled: bool,
    /// The onion service's Ed25519 secret, base64: the `.onion` address is its public key.
    pub onion_secret: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub address: Option<String>,
    #[serde(default)]
    pub invites: Vec<Invite>,
}

/// A one-time invitation into an investigation. Only the token's hash is kept.
#[derive(Clone, Serialize, Deserialize)]
pub struct Invite {
    pub investigation: Uuid,
    pub token_hash: String,
    pub expires: DateTime<Utc>,
}

/// Who writes in this vault: a name and a signing key, made on this device. Never leaves the vault.
#[derive(Clone, Serialize, Deserialize)]
pub struct Identity {
    pub name: String,
    /// Ed25519 secret key, base64.
    pub secret: String,
    pub created: DateTime<Utc>,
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
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct Point {
    pub x: f64,
    pub y: f64,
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
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct InvRef {
    pub head: Id,
    pub title: String,
    pub status: Status,
    /// Milestones (tags): name → version.
    #[serde(default)]
    pub tags: BTreeMap<String, Id>,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Settings {
    pub auto_lock_minutes: u32,
    pub keep_auto_versions_days: u32,
    /// Ask for a strong password: refuse weak ones.
    #[serde(default = "yes")]
    pub strict_passwords: bool,
}

fn yes() -> bool {
    true
}

impl Default for Settings {
    fn default() -> Self {
        Self { auto_lock_minutes: 10, keep_auto_versions_days: 90, strict_passwords: true }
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
    /// This vault's identity object.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub identity: Option<Id>,
    /// Tor sync settings and pending invitations.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub sync: Option<Id>,
}

/// One key of an investigation (a new epoch when a member is removed).
#[derive(Clone, Serialize, Deserialize)]
pub struct KeyEntry {
    pub epoch: u32,
    pub key: String,
}

pub type Keyring = BTreeMap<Uuid, Vec<KeyEntry>>;
