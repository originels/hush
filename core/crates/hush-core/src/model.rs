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
}

/// One key of an investigation (a new epoch when a member is removed).
#[derive(Clone, Serialize, Deserialize)]
pub struct KeyEntry {
    pub epoch: u32,
    pub key: String,
}

pub type Keyring = BTreeMap<Uuid, Vec<KeyEntry>>;
