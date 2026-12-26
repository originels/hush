//! A `.hush` vault: open it, change it, version it (FORMAT.md §5, §6).

use std::collections::{BTreeMap, HashMap};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};

use base64::engine::general_purpose::STANDARD as B64;
use base64::Engine;
use chrono::{DateTime, Utc};
use serde::de::DeserializeOwned;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use uuid::Uuid;

use crate::crypto::{self, Codec, Credentials, KdfParams, Key};
use crate::error::{Error, Result};
use crate::header::{self, Header, HeaderInfo, HEADER_LEN};
use crate::id::{hex, Id};
use crate::model::*;
use crate::shamir;
use crate::store::{RecordMeta, Store, REC_OBJECT, REC_REFS};

mod atlas;
mod account;
mod backup;
mod beside;
mod card;
mod copy;
#[cfg(test)]
mod forward;
mod gov;
mod lock;
mod manual;
mod places;
mod same;
mod share;
mod sights;
mod sign;
mod sync;
mod timeline;
pub use account::{AccountInfo, AccountKey, Device};
pub use gov::{decision_id, replay, Claim, DecisionInfo, Gov, MemberInfo, MembersView, Pending, PendingInfo, SuccessorInfo, CLAIM_DELAY_DAYS};
pub use sync::{parse_invite, serve_peer, serve_peer_at, sync_with, Door, sync_with_password, Ask, LinkInfo, LinkOptions, SyncInfo};
pub use manual::{Incoming, ManualStatus, Stage};
pub use copy::CopyInfo;
pub use atlas::{atlas, cities_in, Atlas, CityName, CountryName};
pub use places::{fold, Choice, Precision, Spot};
pub use sights::{area, sights, Area, Card, Cut, Sight, Stop, Wanted};
pub use same::{Looked, Same};
pub use timeline::{read_date, Moment, Reading};
pub use share::{normalize_code, Offer, OfferedCopy, Outcome, Pick, Received};
pub use sign::{fingerprint, handle, long_fingerprint, onion_address, IdentityInfo, Trust};

const CHUNK_SIZE: usize = 1 << 20;
const PAD: usize = 4096;
const FULL_EVERY: u32 = 64;
const MAX_INFLATE: usize = 256 << 20;
const FLAG_DEFLATE: u8 = 1;

/// How to unlock a vault.
pub enum Unlock {
    Credentials(Credentials),
    /// At least two pieces of the shared recovery code.
    Recovery(Vec<String>),
    /// Unencrypted vaults only.
    None,
}

pub struct CreateOptions {
    pub name: String,
    /// `None`: an unencrypted vault (still compressed and versioned).
    pub credentials: Option<Credentials>,
    pub kdf: KdfParams,
    pub author: String,
}

/// A new element, before it gets its uuid and dates.
#[derive(Debug, Clone)]
pub struct NewItem {
    pub kind: ItemKind,
    pub title: String,
    pub text: Option<String>,
    pub url: Option<String>,
    pub url_at: Option<u32>,
    pub entity_type: Option<String>,
    pub folder: Option<Uuid>,
    pub tags: Vec<String>,
    pub source: Option<String>,
    pub date: Option<DateTime<Utc>>,
    pub place: Option<Place>,
    pub fields: Vec<Field>,
    /// An image already in the project.
    pub photo: Option<Uuid>,
}

impl NewItem {
    pub fn new(kind: ItemKind, title: impl Into<String>) -> Self {
        Self {
            kind,
            title: title.into(),
            text: None,
            url: None,
            url_at: None,
            entity_type: None,
            folder: None,
            tags: vec![],
            source: None,
            date: None,
            place: None,
            fields: vec![],
            photo: None,
        }
    }

    pub fn text(title: impl Into<String>, body: impl Into<String>) -> Self {
        Self { text: Some(body.into()), ..Self::new(ItemKind::Text, title) }
    }

    pub fn link(url: impl Into<String>) -> Self {
        let url = url.into();
        Self { url: Some(url.clone()), ..Self::new(ItemKind::Link, url) }
    }

    pub fn entity(entity_type: impl Into<String>, value: impl Into<String>) -> Self {
        Self { entity_type: Some(entity_type.into()), ..Self::new(ItemKind::Entity, value) }
    }

    pub fn folder(name: impl Into<String>) -> Self {
        Self::new(ItemKind::Folder, name)
    }
}

#[derive(Debug, Clone, Serialize)]
pub struct InvSummary {
    pub uuid: Uuid,
    pub title: String,
    pub status: Status,
    pub head: Id,
    pub tags: BTreeMap<String, Id>,
    /// The decisions about its members, which change without a new version.
    pub log: Option<Id>,
}

/// What the list of projects says of one of them.
#[derive(Debug, Clone, Serialize)]
pub struct Overview {
    /// The last change, and who made it.
    pub changed: DateTime<Utc>,
    pub author: String,
    /// The people who are in now, oneself included.
    pub members: usize,
    pub tree: Tree,
    pub items: Vec<OverviewItem>,
}

/// An item without its content.
#[derive(Debug, Clone, Serialize)]
pub struct OverviewItem {
    pub uuid: Uuid,
    pub kind: ItemKind,
    pub folder: Option<Uuid>,
}

#[derive(Debug, Clone, Serialize)]
pub struct VersionInfo {
    pub id: Id,
    pub date: DateTime<Utc>,
    pub author: String,
    pub kind: VersionKind,
    pub message: String,
    pub actions: Vec<Action>,
    pub parents: Vec<Id>,
    /// The author's public key (hex), when the version is signed.
    pub signer: Option<String>,
    pub trust: Trust,
    /// Manual mode: not sent yet (none: the others have it, or the mode is automatic).
    #[serde(skip_serializing_if = "Option::is_none")]
    pub stage: Option<Stage>,
}

#[derive(Debug, Clone, Serialize)]
pub struct DiffLine {
    pub tag: char,
    pub text: String,
}

#[derive(Debug, Clone, Serialize)]
pub struct Change {
    pub before: Item,
    pub after: Item,
    /// Line by line, when the text changed.
    pub text: Vec<DiffLine>,
}

#[derive(Debug, Clone, Default, Serialize)]
pub struct Diff {
    pub added: Vec<Item>,
    pub removed: Vec<Item>,
    pub changed: Vec<Change>,
    pub links_added: Vec<Link>,
    pub links_removed: Vec<Link>,
}

impl Diff {
    pub fn is_empty(&self) -> bool {
        self.added.is_empty()
            && self.removed.is_empty()
            && self.changed.is_empty()
            && self.links_added.is_empty()
            && self.links_removed.is_empty()
    }
}

#[derive(Serialize, Deserialize)]
struct Refs {
    seq: u64,
    prev: Option<u64>,
    root: Id,
    /// (object, offset, investigation or none for the vault level)
    objects: Vec<(Id, u64, Option<Uuid>)>,
    full: bool,
}

#[derive(Clone, Copy)]
struct Loc {
    at: u64,
    scope: Option<Uuid>,
}

struct Work {
    tree: Tree,
    head: Option<Id>,
    actions: Vec<Action>,
}

pub struct Vault {
    store: Store,
    header: Header,
    dek: Option<Key>,
    vcodec: Codec,
    rcodec: Codec,
    inv_codecs: HashMap<Uuid, Codec>,
    keyring: Keyring,
    keyring_dirty: bool,
    table: HashMap<Id, Loc>,
    new_locs: Vec<(Id, u64, Option<Uuid>)>,
    seq: u64,
    last_refs: Option<u64>,
    since_full: u32,
    root: Root,
    root_id: Option<Id>,
    root_dirty: bool,
    work: HashMap<Uuid, Work>,
    /// Name written in the versions this session makes (the identity's name once there is one).
    pub author: String,
    me: Option<sign::Me>,
    sync: SyncState,
    /// Sync was turned on or off here, not left as it comes.
    sync_chosen: bool,
    /// Item object → its encoding-independent digest.
    digests: HashMap<Id, [u8; 32]>,
    trust: HashMap<Id, Trust>,
    /// Who is in each investigation, for the log it was computed from.
    govs: HashMap<Uuid, (Option<Id>, Gov)>,
    /// The last name each key signed with, up to a head.
    signed_names: HashMap<Uuid, (Id, HashMap<String, gov::SignedName>)>,
    /// Where the account is kept.
    device: Device,
    /// For tests: the date decisions are made at.
    clock: Option<DateTime<Utc>>,
}

/// Reads what the header says, without a password.
pub fn info(path: &Path) -> Result<HeaderInfo> {
    let mut f = std::fs::File::open(path)?;
    let mut buf = vec![0u8; HEADER_LEN];
    f.read_exact(&mut buf).map_err(|_| Error::NotAHush)?;
    Ok(Header::parse(&buf)?.info())
}

impl Vault {
    /// A new vault, written in by the device's account.
    pub fn create(path: &Path, opts: CreateOptions) -> Result<Self> {
        Self::create_on(path, opts, Device::default())
    }

    /// The same, with the account of this device.
    pub fn create_on(path: &Path, opts: CreateOptions, device: Device) -> Result<Self> {
        Self::create_inner(path, opts, Some(device), 0)
    }

    fn create_inner(path: &Path, opts: CreateOptions, device: Option<Device>, purpose: u16) -> Result<Self> {
        let vault_id = crypto::random_bytes::<16>();
        let (header, dek) = match &opts.credentials {
            Some(c) => {
                let salt = crypto::random_bytes::<32>();
                let mut h = Header::new_sealed(vault_id, c.flags() | purpose, opts.kdf, salt);
                let kek = crypto::derive_kek(c, opts.kdf, &salt)?;
                let dek = crypto::random_key();
                h.seal_password_slot(&kek, &dek);
                (h, Some(dek))
            }
            None => (Header::new_plain(vault_id), None),
        };
        let store = Store::create(path, &header.bytes)?;
        let root = Root {
            name: opts.name,
            created: Utc::now(),
            settings: Settings::default(),
            keyring: None,
            investigations: BTreeMap::new(),
            parent: None,
            accounts: vec![],
            identity: None,
            sync: None,
            places: Default::default(),
            extra: Default::default(),
        };
        let mut v = Self::assemble(store, header, dek, root, opts.author);
        v.root_dirty = true;
        if let Some(d) = device {
            v.device = d.for_vault(&hex(&vault_id));
            v.ensure_identity()?;
        }
        v.write_root()?;
        Ok(v)
    }

    pub fn open(path: &Path, unlock: Unlock, author: impl Into<String>) -> Result<Self> {
        Self::open_on(path, unlock, author, Device::default())
    }

    /// The same, with the account of this device.
    pub fn open_on(path: &Path, unlock: Unlock, author: impl Into<String>, device: Device) -> Result<Self> {
        let mut v = Self::read(path, author, |header| match unlock {
            Unlock::Credentials(c) => {
                let f = header.flags();
                if f & header::flags::KEYFILE != 0 && c.keyfile.is_none() {
                    return Err(Error::FactorRequired("le fichier clé"));
                }
                if f & header::flags::HARDWARE != 0 && c.hardware.is_none() {
                    return Err(Error::FactorRequired("la clé physique"));
                }
                let kek = crypto::derive_kek(&c, header.kdf(), &header.salt())?;
                header.unwrap_with_kek(&kek).ok_or(Error::BadCredentials)
            }
            Unlock::Recovery(shares) => {
                let r = zeroize::Zeroizing::new(shamir::combine(&shares)?);
                header.unwrap_with_recovery(&r).ok_or(Error::BadCredentials)
            }
            Unlock::None => Err(Error::BadCredentials),
        })?;
        v.bring_account(device)?;
        Ok(v)
    }

    /// Who is on this device, and what they have in this vault.
    fn bring_account(&mut self, device: Device) -> Result<()> {
        self.device = device.for_vault(&hex(&self.header.vault_id()));
        self.load_account()?;
        self.old_invites();
        Ok(())
    }

    /// What the file holds, with no account in it yet. `key` is asked for the one of the data, if it is encrypted.
    fn read(path: &Path, author: impl Into<String>, key: impl FnOnce(&Header) -> Result<Key>) -> Result<Self> {
        let (mut store, raw, records) = Store::open(path)?;
        let header = Header::parse(&raw)?;
        let dek = if header.is_plain() { None } else { Some(key(&header)?) };
        let placeholder = Root {
            name: String::new(),
            created: Utc::now(),
            settings: Settings::default(),
            keyring: None,
            investigations: BTreeMap::new(),
            parent: None,
            accounts: vec![],
            identity: None,
            sync: None,
            places: Default::default(),
            extra: Default::default(),
        };
        let mut chain = Vec::new();
        let rcodec = make_codec(dek.as_ref(), "refs");
        let vault_id = header.vault_id();
        let mut last: Option<(RecordMeta, Refs)> = None;
        for meta in records.iter().rev().filter(|m| m.kind == REC_REFS) {
            let payload = store.read_payload(meta)?;
            if let Ok(plain) = rcodec.open(&meta.nonce, &refs_aad(&vault_id, meta.at), &payload) {
                if let Ok(refs) = serde_json::from_slice::<Refs>(&plain) {
                    last = Some((*meta, refs));
                    break;
                }
            }
        }
        let (last_meta, last_refs) = last.ok_or_else(|| Error::Corrupt("aucun état enregistré valide".into()))?;
        store.truncate_to(last_meta.end())?;

        // the object table: back along `prev` until a full table
        let seq = last_refs.seq;
        let root_ref = last_refs.root;
        let mut since_full = 0;
        let mut cur = last_refs;
        loop {
            let full = cur.full;
            let prev = cur.prev;
            chain.push(cur);
            if full {
                break;
            }
            since_full += 1;
            let at = prev.ok_or_else(|| Error::Corrupt("table des objets incomplète".into()))?;
            let meta = store.read_meta(at)?;
            let payload = store.read_payload(&meta)?;
            let plain = rcodec
                .open(&meta.nonce, &refs_aad(&vault_id, at), &payload)
                .map_err(|_| Error::Corrupt("ancien état illisible".into()))?;
            cur = serde_json::from_slice(&plain)?;
        }

        let mut v = Self::assemble(store, header, dek, placeholder, author.into());
        for refs in chain.iter().rev() {
            for (id, at, scope) in &refs.objects {
                v.table.insert(*id, Loc { at: *at, scope: *scope });
            }
        }
        v.seq = seq;
        v.last_refs = Some(last_meta.at);
        v.since_full = since_full;
        v.root = v.get_json(root_ref, kind::ROOT)?;
        v.root_id = Some(root_ref);
        if let Some(kid) = v.root.keyring {
            let ring: Keyring = v.get_json(kid, kind::KEYRING)?;
            for (inv, keys) in &ring {
                let entry = keys.iter().max_by_key(|k| k.epoch).ok_or_else(|| Error::Corrupt("trousseau vide".into()))?;
                let ek = decode_key(&entry.key)?;
                v.inv_codecs.insert(*inv, Codec::sealed(&ek, "enquete"));
            }
            v.keyring = ring;
        }
        if v.is_plain() {
            let invs: Vec<Uuid> = v.root.investigations.keys().copied().collect();
            for inv in invs {
                v.inv_codecs.insert(inv, Codec::Plain);
            }
        }
        Ok(v)
    }

    fn assemble(store: Store, header: Header, dek: Option<Key>, root: Root, author: String) -> Self {
        let vcodec = make_codec(dek.as_ref(), "coffre");
        let rcodec = make_codec(dek.as_ref(), "refs");
        Self {
            store,
            header,
            dek,
            vcodec,
            rcodec,
            inv_codecs: HashMap::new(),
            keyring: Keyring::new(),
            keyring_dirty: false,
            table: HashMap::new(),
            new_locs: Vec::new(),
            seq: 0,
            last_refs: None,
            since_full: 0,
            root,
            root_id: None,
            root_dirty: false,
            work: HashMap::new(),
            author,
            me: None,
            sync: SyncState::default(),
            sync_chosen: false,
            digests: HashMap::new(),
            trust: HashMap::new(),
            govs: HashMap::new(),
            signed_names: HashMap::new(),
            device: Device::PerVault,
            clock: None,
        }
    }

    // ── the vault ────────────────────────────────────────────────────────────

    pub fn path(&self) -> &Path {
        &self.store.path
    }

    pub fn name(&self) -> &str {
        &self.root.name
    }

    pub fn rename(&mut self, name: impl Into<String>) {
        self.root.name = name.into();
        self.root_dirty = true;
    }

    pub fn settings(&self) -> &Settings {
        &self.root.settings
    }

    pub fn set_settings(&mut self, mut s: Settings) {
        if s.extra.is_empty() {
            s.extra = self.root.settings.extra.clone();
        }
        self.root.settings = s;
        self.root_dirty = true;
    }

    pub fn is_plain(&self) -> bool {
        self.header.is_plain()
    }

    pub fn header_info(&self) -> HeaderInfo {
        self.header.info()
    }

    /// Whether something has changed since the last save.
    pub fn is_dirty(&self) -> bool {
        self.root_dirty || self.keyring_dirty || self.work.values().any(|w| !w.actions.is_empty())
    }

    /// Records every pending change as automatic versions, durably.
    pub fn save(&mut self) -> Result<()> {
        let dirty: Vec<Uuid> = self.work.iter().filter(|(_, w)| !w.actions.is_empty()).map(|(u, _)| *u).collect();
        for inv in dirty {
            self.commit_inv(inv, VersionKind::Auto, String::new(), None)?;
        }
        self.write_root()
    }

    /// New password, key file or hardware key. The data is not re-encrypted: only the header changes.
    pub fn change_credentials(&mut self, new: &Credentials, kdf: KdfParams) -> Result<()> {
        if self.dek.is_none() {
            return Err(Error::Invalid("ce coffre n'est pas chiffré".into()));
        }
        self.save()?;
        let dek = self.dek.as_ref().unwrap();
        let salt = crypto::random_bytes::<32>();
        let mut h = self.header.rekeyed(new.flags(), kdf, salt);
        let kek = crypto::derive_kek(new, kdf, &salt)?;
        h.seal_password_slot(&kek, dek);
        self.store.rewrite_header(&h.bytes)?;
        self.header = h;
        Ok(())
    }

    /// Makes a recovery code split in `n` pieces, any `threshold` of which open the vault.
    /// The code itself is never written: only the pieces returned here exist.
    pub fn create_recovery(&mut self, threshold: u8, n: u8) -> Result<Vec<String>> {
        if self.dek.is_none() {
            return Err(Error::Invalid("ce coffre n'est pas chiffré".into()));
        }
        self.save()?;
        let dek = self.dek.as_ref().unwrap();
        let r = crypto::random_key();
        let shares = shamir::split(&r, threshold, n)?;
        let mut h = self.header.clone();
        h.seal_recovery_slot(&r, dek);
        self.store.rewrite_header(&h.bytes)?;
        self.header = h;
        Ok(shares)
    }

    pub fn remove_recovery(&mut self) -> Result<()> {
        if self.is_plain() {
            return Err(Error::Invalid("ce coffre n'est pas chiffré".into()));
        }
        self.save()?;
        let mut h = self.header.clone();
        h.clear_slot(header::SLOT_RECOVERY);
        self.store.rewrite_header(&h.bytes)?;
        self.header = h;
        Ok(())
    }

    // ── investigations ───────────────────────────────────────────────────────

    pub fn investigations(&self) -> Vec<InvSummary> {
        let mut list: Vec<InvSummary> = self
            .root
            .investigations
            .iter()
            .map(|(u, r)| InvSummary { uuid: *u, title: r.title.clone(), status: r.status, head: r.head, tags: r.tags.clone(), log: r.log })
            .collect();
        list.sort_by_key(|a| a.title.to_lowercase());
        list
    }

    /// A project at a glance: when it last changed, who is in, and its graph without the contents.
    pub fn overview(&mut self, inv: Uuid) -> Result<Overview> {
        let tree = self.investigation(inv)?;
        let head = self.load(inv)?.head.ok_or_else(|| Error::NotFound("historique".into()))?;
        let last: Version = self.get_json(head, kind::VERSION)?;
        let members = self.members_view(inv)?.members.iter().filter(|m| m.status == "in").count();
        let items = self.items(inv)?.into_iter().map(|i| OverviewItem { uuid: i.uuid, kind: i.kind, folder: i.folder }).collect();
        Ok(Overview { changed: last.date, author: last.author, members, tree, items })
    }

    /// An investigation by uuid, uuid prefix, title, or a unique part of its title.
    pub fn resolve_investigation(&self, query: &str) -> Result<Uuid> {
        let all = self.root.investigations.iter().map(|(u, r)| (*u, r.title.clone())).collect();
        pick(query, all, "projet", "projets")
    }

    pub fn create_investigation(&mut self, title: impl Into<String>) -> Result<Uuid> {
        let title = title.into();
        let uuid = self.new_scope();
        let tree = Tree {
            uuid,
            title: title.clone(),
            status: Status::Open,
            summary: String::new(),
            tags: vec![],
            created: Utc::now(),
            items: BTreeMap::new(),
            trash: BTreeMap::new(),
            links: vec![],
            layout: BTreeMap::new(),
            board: BTreeMap::new(),
            conflicts: vec![],
            members: vec![],
            extra: Default::default(),
        };
        self.work.insert(uuid, Work { tree, head: None, actions: vec![act("create", None, &title)] });
        self.commit_inv(uuid, VersionKind::Auto, String::new(), None)?;
        self.genesis(uuid)?;
        Ok(uuid)
    }

    /// The number and the key of an investigation about to be made.
    fn new_scope(&mut self) -> Uuid {
        let uuid = Uuid::new_v4();
        if self.is_plain() {
            self.inv_codecs.insert(uuid, Codec::Plain);
        } else {
            let ek = crypto::random_key();
            self.inv_codecs.insert(uuid, Codec::sealed(&ek, "enquete"));
            self.keyring.insert(uuid, vec![KeyEntry { epoch: 0, key: B64.encode(ek.as_ref()), extra: Default::default() }]);
            self.keyring_dirty = true;
        }
        uuid
    }

    /// The investigation as it is now, unsaved changes included.
    pub fn investigation(&mut self, inv: Uuid) -> Result<Tree> {
        Ok(self.load(inv)?.tree.clone())
    }

    pub fn set_investigation(
        &mut self,
        inv: Uuid,
        title: Option<String>,
        status: Option<Status>,
        summary: Option<String>,
        tags: Option<Vec<String>>,
    ) -> Result<()> {
        // renaming and the status are the admins'; the summary and tags, every writer's
        self.require(inv, if title.is_some() || status.is_some() { Role::Admin } else { Role::Writer })?;
        let w = self.edit(inv)?;
        if let Some(t) = title {
            w.actions.push(act("rename", None, &t));
            w.tree.title = t;
        }
        if let Some(s) = status {
            w.actions.push(act("status", None, s.label()));
            w.tree.status = s;
        }
        if let Some(s) = summary {
            w.tree.summary = s;
            w.actions.push(act("summary", None, ""));
        }
        if let Some(t) = tags {
            w.tree.tags = t;
            w.actions.push(act("tags", None, ""));
        }
        Ok(())
    }

    /// Takes the investigation out of the vault. Its objects go at the next clean-up.
    pub fn delete_investigation(&mut self, inv: Uuid) -> Result<()> {
        self.root.investigations.remove(&inv).ok_or_else(|| Error::NotFound("projet".into()))?;
        self.work.remove(&inv);
        self.root_dirty = true;
        Ok(())
    }

    /// A checkpoint: freezes the investigation with a message.
    pub fn checkpoint(&mut self, inv: Uuid, message: impl Into<String>) -> Result<Id> {
        self.edit(inv)?;
        let id = self.commit_inv(inv, VersionKind::Checkpoint, message.into(), None)?;
        self.write_root()?;
        Ok(id)
    }

    /// A milestone on a version (the current one by default).
    pub fn tag(&mut self, inv: Uuid, name: impl Into<String>, version: Option<Id>) -> Result<()> {
        let head = match version {
            Some(v) => v,
            None => {
                self.save()?;
                self.root.investigations.get(&inv).ok_or_else(|| Error::NotFound("projet".into()))?.head
            }
        };
        let r = self.root.investigations.get_mut(&inv).ok_or_else(|| Error::NotFound("projet".into()))?;
        r.tags.insert(name.into(), head);
        self.root_dirty = true;
        Ok(())
    }

    // ── items ────────────────────────────────────────────────────────────────

    pub fn add_item(&mut self, inv: Uuid, n: NewItem) -> Result<Uuid> {
        let item = Item {
            uuid: Uuid::new_v4(),
            kind: n.kind,
            title: n.title,
            text: n.text,
            url: n.url,
            url_at: n.url_at,
            photo: n.photo,
            entity_type: n.entity_type,
            file: None,
            folder: n.folder,
            tags: n.tags,
            starred: false,
            source: n.source,
            date: n.date,
            place: n.place,
            created: Utc::now(),
            color: None,
            fields: clean_fields(n.fields),
            added_by: self.author.clone(),
            extra: Default::default(),
        };
        self.insert_item(inv, item, "add")
    }

    fn insert_item(&mut self, inv: Uuid, item: Item, op: &str) -> Result<Uuid> {
        self.edit(inv)?;
        let id = self.put_json(Some(inv), kind::ITEM, &item)?;
        let w = self.work.get_mut(&inv).unwrap();
        w.tree.items.insert(item.uuid, id);
        w.actions.push(act(op, Some(item.uuid), &item.title));
        Ok(item.uuid)
    }

    /// Stores a file in pieces of 1 MiB; a 1 GB video never sits whole in memory.
    pub fn add_file(&mut self, inv: Uuid, name: &str, mime: &str, mut reader: impl Read, folder: Option<Uuid>) -> Result<Uuid> {
        self.edit(inv)?;
        let mut chunks = Vec::new();
        let mut size = 0u64;
        let mut hasher = Sha256::new();
        let mut buf = vec![0u8; CHUNK_SIZE];
        loop {
            let n = read_full(&mut reader, &mut buf)?;
            if n == 0 {
                break;
            }
            hasher.update(&buf[..n]);
            size += n as u64;
            chunks.push(self.put(Some(inv), kind::CHUNK, &buf[..n])?);
            if n < CHUNK_SIZE {
                break;
            }
        }
        let file_id = self.put_json(Some(inv), kind::FILE, &FileObj { size, chunks, extra: Default::default() })?;
        let kind = if mime.starts_with("image/") { ItemKind::Image } else { ItemKind::File };
        let mut n = NewItem::new(kind, name);
        n.folder = folder;
        let item = Item {
            uuid: Uuid::new_v4(),
            kind: n.kind,
            title: n.title,
            text: None,
            url: None,
            url_at: None,
            photo: None,
            entity_type: None,
            file: Some(FileRef {
                id: file_id,
                name: name.to_string(),
                mime: mime.to_string(),
                size,
                sha256: hex(&hasher.finalize()),
                extra: Default::default(),
            }),
            folder,
            tags: vec![],
            starred: false,
            source: None,
            date: None,
            place: None,
            created: Utc::now(),
            color: None,
            fields: vec![],
            added_by: self.author.clone(),
            extra: Default::default(),
        };
        self.insert_item(inv, item, "add")
    }

    /// A file, or a whole folder with its tree (hidden files skipped).
    pub fn add_path(&mut self, inv: Uuid, path: &Path, folder: Option<Uuid>) -> Result<Uuid> {
        let name = path
            .file_name()
            .map(|n| n.to_string_lossy().into_owned())
            .ok_or_else(|| Error::Invalid(format!("chemin sans nom : {}", path.display())))?;
        if path.is_dir() {
            let mut n = NewItem::folder(&name);
            n.folder = folder;
            let me = self.add_item(inv, n)?;
            let mut entries: Vec<PathBuf> = std::fs::read_dir(path)?
                .filter_map(|e| e.ok().map(|e| e.path()))
                .filter(|p| !p.file_name().map(|n| n.to_string_lossy().starts_with('.')).unwrap_or(true))
                .collect();
            entries.sort();
            for p in entries {
                self.add_path(inv, &p, Some(me))?;
            }
            Ok(me)
        } else {
            let f = std::fs::File::open(path)?;
            self.add_file(inv, &name, mime_for(path), std::io::BufReader::new(f), folder)
        }
    }

    pub fn items(&mut self, inv: Uuid) -> Result<Vec<Item>> {
        let ids: Vec<Id> = self.load(inv)?.tree.items.values().copied().collect();
        let mut items = ids.into_iter().map(|id| self.get_json::<Item>(id, kind::ITEM)).collect::<Result<Vec<_>>>()?;
        items.sort_by_key(|a| a.created);
        Ok(items)
    }

    pub fn trash(&mut self, inv: Uuid) -> Result<Vec<Item>> {
        let ids: Vec<Id> = self.load(inv)?.tree.trash.values().copied().collect();
        ids.into_iter().map(|id| self.get_json::<Item>(id, kind::ITEM)).collect()
    }

    pub fn item(&mut self, inv: Uuid, uuid: Uuid) -> Result<Item> {
        let id = *self.load(inv)?.tree.items.get(&uuid).ok_or_else(|| Error::NotFound(format!("élément {uuid}")))?;
        self.get_json(id, kind::ITEM)
    }

    /// An item by uuid, uuid prefix, title, or a unique part of its title.
    pub fn resolve_item(&mut self, inv: Uuid, query: &str) -> Result<Uuid> {
        let all = self.items(inv)?.into_iter().map(|i| (i.uuid, i.title)).collect();
        pick(query, all, "élément", "éléments")
    }

    pub fn update_item(&mut self, inv: Uuid, uuid: Uuid, f: impl FnOnce(&mut Item)) -> Result<()> {
        let old = self.item(inv, uuid)?;
        let mut new = old.clone();
        f(&mut new);
        new.uuid = uuid;
        new.file = old.file.clone();
        keep_unknown(&old, &mut new);
        if new == old {
            return Ok(());
        }
        self.insert_item(inv, new, "edit").map(|_| ())
    }

    /// Moves an item to the vault's trash.
    pub fn delete_item(&mut self, inv: Uuid, uuid: Uuid) -> Result<()> {
        let w = self.edit(inv)?;
        let id = w.tree.items.remove(&uuid).ok_or_else(|| Error::NotFound(format!("élément {uuid}")))?;
        w.tree.trash.insert(uuid, id);
        w.actions.push(act("delete", Some(uuid), ""));
        Ok(())
    }

    pub fn restore_item(&mut self, inv: Uuid, uuid: Uuid) -> Result<()> {
        let w = self.edit(inv)?;
        let id = w.tree.trash.remove(&uuid).ok_or_else(|| Error::NotFound(format!("élément {uuid} dans la corbeille")))?;
        w.tree.items.insert(uuid, id);
        w.actions.push(act("undelete", Some(uuid), ""));
        Ok(())
    }

    /// Writes the content of a file item; returns its size.
    pub fn read_file(&mut self, inv: Uuid, uuid: Uuid, out: &mut impl Write) -> Result<u64> {
        let item = self.item(inv, uuid)?;
        let fref = item.file.ok_or_else(|| Error::Invalid(format!("« {} » n'est pas un fichier", item.title)))?;
        let fobj: FileObj = self.get_json(fref.id, kind::FILE)?;
        let mut written = 0u64;
        for c in fobj.chunks {
            let (k, data) = self.get(c)?;
            if k != kind::CHUNK {
                return Err(Error::Corrupt("morceau de fichier attendu".into()));
            }
            out.write_all(&data)?;
            written += data.len() as u64;
        }
        if written != fobj.size {
            return Err(Error::Corrupt("taille de fichier incohérente".into()));
        }
        Ok(written)
    }

    /// A part of a file item, `len` bytes from `at` or what is left of them: to show a long video, only the
    /// pieces it needs are read.
    pub fn read_part(&mut self, inv: Uuid, uuid: Uuid, at: u64, len: usize) -> Result<Vec<u8>> {
        let item = self.item(inv, uuid)?;
        let fref = item.file.ok_or_else(|| Error::Invalid(format!("« {} » n'est pas un fichier", item.title)))?;
        let fobj: FileObj = self.get_json(fref.id, kind::FILE)?;
        let end = at.saturating_add(len as u64).min(fobj.size);
        let mut out = Vec::new();
        let mut pos = at;
        while pos < end {
            let i = (pos / CHUNK_SIZE as u64) as usize;
            let c = *fobj.chunks.get(i).ok_or_else(|| Error::Corrupt("taille de fichier incohérente".into()))?;
            let (k, data) = self.get(c)?;
            if k != kind::CHUNK {
                return Err(Error::Corrupt("morceau de fichier attendu".into()));
            }
            // every piece is full but the last one: that is how the place of each is known
            let begin = i as u64 * CHUNK_SIZE as u64;
            if data.len() as u64 != (fobj.size - begin).min(CHUNK_SIZE as u64) {
                return Err(Error::Corrupt("taille de fichier incohérente".into()));
            }
            let stop = end.min(begin + data.len() as u64);
            out.extend_from_slice(&data[(pos - begin) as usize..(stop - begin) as usize]);
            pos = stop;
        }
        Ok(out)
    }

    pub fn link(&mut self, inv: Uuid, from: Uuid, to: Uuid, label: impl Into<String>) -> Result<()> {
        let label = label.into();
        let w = self.load(inv)?;
        for u in [from, to] {
            if !w.tree.items.contains_key(&u) {
                return Err(Error::NotFound(format!("élément {u}")));
            }
        }
        if w.tree.links.iter().any(|l| l.from == from && l.to == to && l.label == label) {
            return Ok(());
        }
        w.actions.push(act("link", Some(from), &label));
        w.tree.links.push(Link { from, to, label, extra: Default::default() });
        Ok(())
    }

    /// Moves a card on the graph.
    pub fn move_card(&mut self, inv: Uuid, uuid: Uuid, x: f64, y: f64) -> Result<()> {
        let w = self.edit(inv)?;
        if !w.tree.items.contains_key(&uuid) {
            return Err(Error::NotFound(format!("élément {uuid}")));
        }
        let p = Point {
            x: x.round(),
            y: y.round(),
            extra: w.tree.layout.get(&uuid).map(|p| p.extra.clone()).unwrap_or_default(),
        };
        if w.tree.layout.get(&uuid) != Some(&p) {
            w.tree.layout.insert(uuid, p);
            if !w.actions.iter().any(|a| a.op == "move" && a.item == Some(uuid)) {
                w.actions.push(act("move", Some(uuid), ""));
            }
        }
        Ok(())
    }

    /// Adds or replaces elements of the drawing board. Each element is a JSON object with a string `id`.
    pub fn board_put(&mut self, inv: Uuid, elements: Vec<serde_json::Value>) -> Result<()> {
        let w = self.edit(inv)?;
        let mut changed = false;
        for e in elements {
            let id = e.get("id").and_then(|v| v.as_str()).ok_or_else(|| Error::Invalid("élément sans id".into()))?.to_string();
            if w.tree.board.get(&id) != Some(&e) {
                w.tree.board.insert(id, e);
                changed = true;
            }
        }
        if changed && !w.actions.iter().any(|a| a.op == "draw") {
            w.actions.push(act("draw", None, ""));
        }
        Ok(())
    }

    /// Takes elements off the drawing board.
    pub fn board_remove(&mut self, inv: Uuid, ids: &[String]) -> Result<()> {
        let w = self.edit(inv)?;
        let before = w.tree.board.len();
        w.tree.board.retain(|k, _| !ids.contains(k));
        if w.tree.board.len() != before && !w.actions.iter().any(|a| a.op == "draw") {
            w.actions.push(act("draw", None, ""));
        }
        Ok(())
    }

    /// Changes what an arrow says.
    pub fn relabel_link(&mut self, inv: Uuid, from: Uuid, to: Uuid, label: impl Into<String>) -> Result<()> {
        let label = label.into();
        let w = self.edit(inv)?;
        let l = w
            .tree
            .links
            .iter_mut()
            .find(|l| l.from == from && l.to == to)
            .ok_or_else(|| Error::NotFound("lien".into()))?;
        if l.label != label {
            l.label = label.clone();
            w.actions.push(act("relabel", Some(from), &label));
        }
        Ok(())
    }

    /// Turns an arrow around.
    pub fn reverse_link(&mut self, inv: Uuid, from: Uuid, to: Uuid) -> Result<()> {
        let w = self.edit(inv)?;
        let i = w
            .tree
            .links
            .iter()
            .position(|l| l.from == from && l.to == to)
            .ok_or_else(|| Error::NotFound("lien".into()))?;
        if w.tree.links.iter().any(|l| l.from == to && l.to == from) {
            return Err(Error::Invalid("il y a déjà une flèche dans l'autre sens".into()));
        }
        let l = &mut w.tree.links[i];
        std::mem::swap(&mut l.from, &mut l.to);
        let label = l.label.clone();
        w.actions.push(act("reverse", Some(to), &label));
        Ok(())
    }

    pub fn unlink(&mut self, inv: Uuid, from: Uuid, to: Uuid) -> Result<()> {
        let w = self.edit(inv)?;
        let before = w.tree.links.len();
        w.tree.links.retain(|l| !(l.from == from && l.to == to));
        if w.tree.links.len() != before {
            w.actions.push(act("unlink", Some(from), ""));
        }
        Ok(())
    }

    // ── history ──────────────────────────────────────────────────────────────

    /// Every recorded version, newest first (first parents).
    pub fn history(&mut self, inv: Uuid) -> Result<Vec<VersionInfo>> {
        let mut out = Vec::new();
        let mut cur = Some(self.load(inv)?.head.ok_or_else(|| Error::NotFound("historique".into()))?);
        let stages = self.stages(inv)?;
        while let Some(id) = cur {
            let mut v = self.version_info(id)?;
            cur = v.parents.first().copied();
            v.stage = stages.of(id);
            out.push(v);
        }
        Ok(out)
    }

    fn version_info(&mut self, id: Id) -> Result<VersionInfo> {
        let v: Version = self.get_json(id, kind::VERSION)?;
        Ok(VersionInfo {
            id,
            date: v.date,
            author: v.author,
            kind: v.kind,
            message: v.message,
            actions: v.actions,
            parents: v.parents,
            signer: v.signer,
            trust: self.verify(id)?,
            stage: None,
        })
    }

    /// A version by id prefix (6+ hex digits) or milestone name.
    pub fn resolve_version(&mut self, inv: Uuid, query: &str) -> Result<Id> {
        let q = query.trim().to_lowercase();
        if let Some(r) = self.root.investigations.get(&inv) {
            if let Some(id) = r.tags.get(query.trim()) {
                return Ok(*id);
            }
        }
        if q.len() < 6 {
            return Err(Error::Invalid("donne au moins 6 caractères de l'identifiant de version".into()));
        }
        let hits: Vec<Id> = self.history(inv)?.into_iter().map(|v| v.id).filter(|id| id.hex().starts_with(&q)).collect();
        match hits.len() {
            1 => Ok(hits[0]),
            0 => Err(Error::NotFound(format!("version {q}"))),
            _ => Err(Error::Invalid(format!("plusieurs versions commencent par {q}"))),
        }
    }

    pub fn tree_at(&mut self, inv: Uuid, version: Id) -> Result<Tree> {
        let v: Version = self.get_json(version, kind::VERSION)?;
        // a copy keeps the versions of the original it comes from
        if v.investigation != inv && !self.is_plain() && self.table.get(&version).is_none_or(|l| l.scope != Some(inv)) {
            return Err(Error::Invalid("cette version appartient à un autre projet".into()));
        }
        self.get_json(v.tree, kind::TREE)
    }

    /// The versions where one item changed, newest first, with the item as it was then
    /// (`None`: deleted or not yet created).
    pub fn item_history(&mut self, inv: Uuid, uuid: Uuid) -> Result<Vec<(VersionInfo, Option<Item>)>> {
        let versions = self.history(inv)?;
        let mut states = Vec::with_capacity(versions.len());
        for v in &versions {
            let t = self.tree_at(inv, v.id)?;
            states.push(t.items.get(&uuid).copied());
        }
        let mut out = Vec::new();
        for (i, v) in versions.into_iter().enumerate() {
            let older = states.get(i + 1).copied().flatten();
            if states[i] != older {
                let item = match states[i] {
                    Some(id) => Some(self.get_json(id, kind::ITEM)?),
                    None => None,
                };
                out.push((v, item));
            }
        }
        Ok(out)
    }

    /// For tests: an item object, wherever it is kept.
    #[doc(hidden)]
    pub fn item_object(&mut self, id: Id) -> Result<Item> {
        self.get_json(id, kind::ITEM)
    }

    /// For tests: every parent of a version, not only the first.
    #[doc(hidden)]
    pub fn parents_of(&mut self, id: Id) -> Result<Vec<Id>> {
        Ok(self.get_json::<Version>(id, kind::VERSION)?.parents)
    }

    /// What changed between a version and another one (or the current state).
    pub fn diff(&mut self, inv: Uuid, from: Id, to: Option<Id>) -> Result<Diff> {
        let a = self.tree_at(inv, from)?;
        let b = match to {
            Some(v) => self.tree_at(inv, v)?,
            None => self.investigation(inv)?,
        };
        self.diff_trees(&a, &b)
    }

    fn diff_trees(&mut self, a: &Tree, b: &Tree) -> Result<Diff> {
        let mut d = Diff::default();
        for (u, id) in &b.items {
            match a.items.get(u) {
                None => d.added.push(self.get_json(*id, kind::ITEM)?),
                Some(old) if old != id => {
                    let before: Item = self.get_json(*old, kind::ITEM)?;
                    let after: Item = self.get_json(*id, kind::ITEM)?;
                    let text = text_diff(before.text.as_deref().unwrap_or(""), after.text.as_deref().unwrap_or(""));
                    d.changed.push(Change { before, after, text });
                }
                _ => {}
            }
        }
        for (u, id) in &a.items {
            if !b.items.contains_key(u) {
                d.removed.push(self.get_json(*id, kind::ITEM)?);
            }
        }
        d.links_added = b.links.iter().filter(|l| !a.links.contains(l)).cloned().collect();
        d.links_removed = a.links.iter().filter(|l| !b.links.contains(l)).cloned().collect();
        Ok(d)
    }

    /// Puts the investigation back as it was. Nothing is lost: this is a new version.
    pub fn restore(&mut self, inv: Uuid, version: Id) -> Result<Id> {
        let tree = self.tree_at(inv, version)?;
        let w = self.edit(inv)?;
        // a version from before the copy was made names the original and its members
        let mut tree = tree;
        if tree.uuid != inv {
            tree.uuid = inv;
            tree.members = w.tree.members.clone();
        }
        w.tree = tree;
        w.actions.push(act("restore", None, &version.short()));
        let id = self.commit_inv(inv, VersionKind::Restore, format!("restauration de {}", version.short()), None)?;
        self.write_root()?;
        Ok(id)
    }

    // ── internals ────────────────────────────────────────────────────────────

    /// The investigation, to change it: only for people allowed to write.
    fn edit(&mut self, inv: Uuid) -> Result<&mut Work> {
        self.require(inv, Role::Writer)?;
        self.load(inv)
    }

    /// For tests: decisions are made at this date (None: now).
    #[doc(hidden)]
    pub fn set_clock(&mut self, at: Option<DateTime<Utc>>) {
        self.clock = at;
        self.govs.clear();
        self.signed_names.clear();
    }

    fn now(&self) -> DateTime<Utc> {
        self.clock.unwrap_or_else(Utc::now)
    }

    fn load(&mut self, inv: Uuid) -> Result<&mut Work> {
        if !self.work.contains_key(&inv) {
            let head = self.root.investigations.get(&inv).ok_or_else(|| Error::NotFound(format!("projet {inv}")))?.head;
            let v: Version = self.get_json(head, kind::VERSION)?;
            let tree: Tree = self.get_json(v.tree, kind::TREE)?;
            self.work.insert(inv, Work { tree, head: Some(head), actions: vec![] });
        }
        Ok(self.work.get_mut(&inv).unwrap())
    }

    fn commit_inv(&mut self, inv: Uuid, kind_: VersionKind, message: String, extra_parent: Option<Id>) -> Result<Id> {
        self.ensure_identity()?;
        self.ensure_persona(inv)?;
        self.enlist(inv)?;
        let (tree, head, actions) = {
            let w = self.work.get(&inv).ok_or_else(|| Error::NotFound("projet".into()))?;
            (w.tree.clone(), w.head, w.actions.clone())
        };
        let mut parents: Vec<Id> = head.into_iter().chain(extra_parent).collect();
        let mut actions = actions;
        // Moving cards and drawing are layout, not content: successive ones by the same person make one version.
        let only_moves = |a: &[Action]| !a.is_empty() && a.iter().all(|x| x.op == "move" || x.op == "draw");
        if kind_ == VersionKind::Auto && only_moves(&actions) {
            if let Some(h) = head {
                let prev: Version = self.get_json(h, kind::VERSION)?;
                // a milestone, or a version manual mode marks: never written over
                let tagged = self.root.investigations.get(&inv).is_some_and(|r| {
                    r.tags.values().any(|t| *t == h) || r.lines.as_ref().is_some_and(|l| l.published == h || l.ready == h)
                });
                if prev.kind == VersionKind::Auto && prev.author == self.author && only_moves(&prev.actions) && !tagged && prev.extra.is_empty() {
                    parents = prev.parents;
                    for a in prev.actions.into_iter().rev() {
                        if !actions.iter().any(|x| x.item == a.item) {
                            actions.insert(0, a);
                        }
                    }
                }
            }
        }
        let vid = self.write_version(inv, &tree, parents, kind_, message, actions)?;
        let w = self.work.get_mut(&inv).unwrap();
        w.head = Some(vid);
        w.actions.clear();
        let (tags, log, lines, copy_of, cards, extra) = self
            .root
            .investigations
            .get(&inv)
            .map(|r| (r.tags.clone(), r.log, r.lines.clone(), r.copy_of.clone(), r.cards, r.extra.clone()))
            .unwrap_or_default();
        self.root
            .investigations
            .insert(inv, InvRef { head: vid, title: tree.title.clone(), status: tree.status, tags, log, lines, copy_of, cards, extra });
        self.root_dirty = true;
        Ok(vid)
    }

    /// Signs and stores a version, without moving anything to it.
    fn write_version(&mut self, inv: Uuid, tree: &Tree, parents: Vec<Id>, kind_: VersionKind, message: String, actions: Vec<Action>) -> Result<Id> {
        let tree_id = self.put_json(Some(inv), kind::TREE, tree)?;
        // signed as every copy will read it
        let tree: Tree = self.get_json(tree_id, kind::TREE)?;
        let mut version = Version {
            investigation: inv,
            tree: tree_id,
            parents,
            author: self.author.clone(),
            date: Utc::now(),
            kind: kind_,
            message,
            actions,
            digest: None,
            signer: None,
            signature: None,
            extra: Default::default(),
        };
        self.sign_version(&mut version, &tree)?;
        self.put_json(Some(inv), kind::VERSION, &version)
    }

    fn write_root(&mut self) -> Result<()> {
        if !self.root_dirty && !self.keyring_dirty && self.new_locs.is_empty() {
            return Ok(());
        }
        if self.keyring_dirty {
            let ring = std::mem::take(&mut self.keyring);
            let kid = self.put_json(None, kind::KEYRING, &ring);
            self.keyring = ring;
            self.root.keyring = Some(kid?);
            self.keyring_dirty = false;
        }
        self.root.parent = self.root_id;
        let root = self.root.clone();
        let rid = self.put_json(None, kind::ROOT, &root)?;
        self.store.sync()?;

        let full = self.last_refs.is_none() || self.since_full + 1 >= FULL_EVERY;
        let objects = if full {
            self.table.iter().map(|(id, l)| (*id, l.at, l.scope)).collect()
        } else {
            self.new_locs.clone()
        };
        let refs = Refs { seq: self.seq + 1, prev: self.last_refs, root: rid, objects, full };
        let at = self.store.end;
        let (nonce, payload) = self.rcodec.seal(&refs_aad(&self.header.vault_id(), at), &serde_json::to_vec(&refs)?);
        self.store.check_unchanged()?;
        self.store.append(REC_REFS, &nonce, &payload)?;
        self.store.sync()?;

        self.seq += 1;
        self.last_refs = Some(at);
        self.since_full = if full { 0 } else { self.since_full + 1 };
        self.new_locs.clear();
        self.root_id = Some(rid);
        self.root_dirty = false;
        Ok(())
    }

    fn codec(&self, scope: Option<Uuid>) -> Result<&Codec> {
        match scope {
            None => Ok(&self.vcodec),
            Some(u) => self.inv_codecs.get(&u).ok_or_else(|| Error::NotFound(format!("clé du projet {u}"))),
        }
    }

    fn scope_bytes(&self, scope: Option<Uuid>) -> [u8; 16] {
        scope.map(|u| *u.as_bytes()).unwrap_or_else(|| self.header.vault_id())
    }

    fn put(&mut self, scope: Option<Uuid>, kind_: u8, data: &[u8]) -> Result<Id> {
        let codec = self.codec(scope)?;
        let id = codec.id(kind_, data);
        if let Some(l) = self.table.get(&id) {
            if l.scope == scope {
                return Ok(id);
            }
        }
        let level = if kind_ == kind::CHUNK { 1 } else { 6 };
        let packed = miniz_oxide::deflate::compress_to_vec(data, level);
        let (flags, body) = if packed.len() + packed.len() / 20 < data.len() { (FLAG_DEFLATE, &packed[..]) } else { (0, data) };
        let mut plain = Vec::with_capacity(38 + body.len() + PAD);
        plain.push(kind_);
        plain.push(flags);
        plain.extend_from_slice(&id.0);
        plain.extend_from_slice(&(body.len() as u32).to_le_bytes());
        plain.extend_from_slice(body);
        if kind_ == kind::CHUNK && codec.is_sealed() {
            let padded = plain.len().div_ceil(PAD) * PAD;
            plain.resize(padded, 0);
        }
        let mut aad = self.scope_bytes(scope).to_vec();
        aad.extend_from_slice(&id.0);
        let (nonce, payload) = self.codec(scope)?.seal(&aad, &plain);
        self.store.check_unchanged()?;
        let at = self.store.append(REC_OBJECT, &nonce, &payload)?;
        self.table.insert(id, Loc { at, scope });
        self.new_locs.push((id, at, scope));
        Ok(id)
    }

    fn get(&mut self, id: Id) -> Result<(u8, Vec<u8>)> {
        let loc = *self.table.get(&id).ok_or_else(|| Error::NotFound(format!("objet {}", id.short())))?;
        let meta = self.store.read_meta(loc.at)?;
        if meta.kind != REC_OBJECT {
            return Err(Error::Corrupt("objet attendu".into()));
        }
        let payload = self.store.read_payload(&meta)?;
        let mut aad = self.scope_bytes(loc.scope).to_vec();
        aad.extend_from_slice(&id.0);
        let codec = self.codec(loc.scope)?;
        let plain = codec.open(&meta.nonce, &aad, &payload)?;
        if plain.len() < 38 || plain[2..34] != id.0 {
            return Err(Error::Corrupt("objet substitué".into()));
        }
        let kind_ = plain[0];
        let len = u32::from_le_bytes(plain[34..38].try_into().unwrap()) as usize;
        let body = plain.get(38..38 + len).ok_or_else(|| Error::Corrupt("objet tronqué".into()))?;
        let data = if plain[1] & FLAG_DEFLATE != 0 {
            miniz_oxide::inflate::decompress_to_vec_with_limit(body, MAX_INFLATE)
                .map_err(|_| Error::Corrupt("compression illisible".into()))?
        } else {
            body.to_vec()
        };
        if codec.id(kind_, &data) != id {
            return Err(Error::Corrupt("contenu d'objet modifié".into()));
        }
        Ok((kind_, data))
    }

    fn put_json<T: Serialize>(&mut self, scope: Option<Uuid>, kind_: u8, v: &T) -> Result<Id> {
        let data = serde_json::to_vec(v)?;
        self.put(scope, kind_, &data)
    }

    fn get_json<T: DeserializeOwned>(&mut self, id: Id, expected: u8) -> Result<T> {
        let (k, data) = self.get(id)?;
        if k != expected {
            return Err(Error::Corrupt(format!("type d'objet inattendu ({k} au lieu de {expected})")));
        }
        Ok(serde_json::from_slice(&data)?)
    }
}

/// Exact uuid, then exact title, then uuid prefix, then a part of the title: the first that is unique.
fn pick(query: &str, all: Vec<(Uuid, String)>, one: &str, many: &str) -> Result<Uuid> {
    let q = query.trim().to_lowercase();
    let matches = |step: u8, c: &(Uuid, String)| match step {
        0 => c.0.to_string() == q,
        1 => c.1.to_lowercase() == q,
        2 => q.len() >= 4 && c.0.to_string().starts_with(&q),
        _ => !q.is_empty() && c.1.to_lowercase().contains(&q),
    };
    for step in 0..4u8 {
        let hits: Vec<Uuid> = all.iter().filter(|c| matches(step, c)).map(|c| c.0).collect();
        match hits.len() {
            0 => continue,
            1 => return Ok(hits[0]),
            _ => return Err(Error::Invalid(format!("plusieurs {many} correspondent à « {} »", query.trim()))),
        }
    }
    Err(Error::NotFound(format!("{one} « {} »", query.trim())))
}

fn make_codec(dek: Option<&Key>, label: &str) -> Codec {
    match dek {
        Some(k) => Codec::sealed(k, label),
        None => Codec::Plain,
    }
}

fn refs_aad(vault_id: &[u8; 16], at: u64) -> Vec<u8> {
    let mut aad = b"refs".to_vec();
    aad.extend_from_slice(vault_id);
    aad.extend_from_slice(&at.to_le_bytes());
    aad
}

fn decode_key(s: &str) -> Result<Key> {
    let v = zeroize::Zeroizing::new(B64.decode(s).map_err(|_| Error::Corrupt("clé de projet illisible".into()))?);
    let arr: [u8; 32] = v.as_slice().try_into().map_err(|_| Error::Corrupt("clé de projet de mauvaise taille".into()))?;
    Ok(zeroize::Zeroizing::new(arr))
}

fn act(op: &str, item: Option<Uuid>, detail: &str) -> Action {
    Action { op: op.into(), item, detail: detail.into(), extra: Default::default() }
}

/// The app sends back the details and the place it knows: what it does not know of them stays.
fn keep_unknown(old: &Item, new: &mut Item) {
    for f in new.fields.iter_mut().filter(|f| f.extra.is_empty()) {
        if let Some(o) = old.fields.iter().find(|o| o.name.eq_ignore_ascii_case(&f.name)) {
            f.extra = o.extra.clone();
        }
    }
    if let (Some(o), Some(n)) = (&old.place, &mut new.place) {
        if n.extra.is_empty() && (n.lat, n.lon) == (o.lat, o.lon) {
            n.extra = o.extra.clone();
        }
    }
}

fn read_full(r: &mut impl Read, buf: &mut [u8]) -> Result<usize> {
    let mut n = 0;
    while n < buf.len() {
        match r.read(&mut buf[n..]) {
            Ok(0) => break,
            Ok(k) => n += k,
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => {}
            Err(e) => return Err(e.into()),
        }
    }
    Ok(n)
}

fn text_diff(a: &str, b: &str) -> Vec<DiffLine> {
    if a == b {
        return vec![];
    }
    similar::TextDiff::from_lines(a, b)
        .iter_all_changes()
        .map(|c| DiffLine {
            tag: match c.tag() {
                similar::ChangeTag::Delete => '-',
                similar::ChangeTag::Insert => '+',
                similar::ChangeTag::Equal => ' ',
            },
            text: c.value().trim_end_matches('\n').to_string(),
        })
        .collect()
}

/// A MIME type from the file extension.
pub fn mime_for(path: &Path) -> &'static str {
    let ext = path.extension().map(|e| e.to_string_lossy().to_lowercase()).unwrap_or_default();
    match ext.as_str() {
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "gif" => "image/gif",
        "webp" => "image/webp",
        "heic" => "image/heic",
        "tif" | "tiff" => "image/tiff",
        "svg" => "image/svg+xml",
        "pdf" => "application/pdf",
        "txt" | "log" => "text/plain",
        "md" => "text/markdown",
        "csv" => "text/csv",
        "json" => "application/json",
        "html" | "htm" => "text/html",
        "eml" => "message/rfc822",
        "zip" => "application/zip",
        "mp4" | "m4v" => "video/mp4",
        "mov" => "video/quicktime",
        "mp3" => "audio/mpeg",
        "m4a" => "audio/mp4",
        "wav" => "audio/wav",
        "doc" => "application/msword",
        "docx" => "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "xlsx" => "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        _ => "application/octet-stream",
    }
}
