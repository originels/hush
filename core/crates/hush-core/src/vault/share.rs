//! Sharing one investigation through a file, and merging what comes back (docs/SYNC.md, step 1).
//!
//! A share is an ordinary `.hush` file holding one investigation and its whole history, locked by
//! a one-time code. The investigation keeps its key and its uuid, so the copies stay one
//! investigation: when a share comes back, its versions are added and the two heads are merged.

use std::collections::{BTreeSet, HashMap, HashSet, VecDeque};
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};
use serde_json::Value;
use uuid::Uuid;

use super::{act, decode_key, CreateOptions, Unlock, Vault, B64};
use crate::crypto::{self, Codec, Credentials, KdfParams};
use crate::error::{Error, Result};
use crate::header::flags;
use crate::id::Id;
use crate::model::*;
use crate::unknown::{merge_extra, merge_tables, pick3};
use base64::Engine;

/// No 0/O, 1/I: easy to read aloud and to type.
const ALPHABET: &[u8; 32] = b"ABCDEFGHJKLMNPQRSTUVWXYZ23456789";

/// 20 characters, 100 bits, shown as `K7QF-2M9X-HD4R-PW8N-Z3TA`.
fn new_code() -> String {
    let bytes = crypto::random_bytes::<20>();
    let chars: Vec<char> = bytes.iter().map(|b| ALPHABET[(*b & 31) as usize] as char).collect();
    chars.chunks(4).map(|c| c.iter().collect::<String>()).collect::<Vec<_>>().join("-")
}

/// A code as typed: any case, spaces or dashes anywhere.
pub fn normalize_code(s: &str) -> String {
    let clean: Vec<char> = s.chars().filter(|c| c.is_ascii_alphanumeric()).map(|c| c.to_ascii_uppercase()).collect();
    clean.chunks(4).map(|c| c.iter().collect::<String>()).collect::<Vec<_>>().join("-")
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Outcome {
    /// The investigation was not in this vault: it is now.
    New,
    /// Nothing in the share that this vault did not have.
    UpToDate,
    /// Only the other side had changed: this copy simply moved forward.
    FastForward,
    /// Both sides had changed: a merge version joins them.
    Merged,
    /// Manual mode: received, and waiting to be taken in.
    Held,
}

/// The marks of manual mode in a copy. What waited to be taken in is left: its author still has it.
fn moved_lines(l: &Lines, map: &HashMap<Id, Id>) -> Option<Lines> {
    Some(Lines { published: *map.get(&l.published)?, ready: *map.get(&l.ready)?, inbox: vec![], extra: Default::default() })
}

/// Two versions put together: the result, before it is written.
pub(super) struct Join {
    pub received: Received,
    pub tree: Tree,
    /// Who made the other version.
    pub author: String,
}

impl Join {
    pub fn action(&self) -> Action {
        let r = &self.received;
        act("merge", None, &format!("{} : {} ajouté(s), {} modifié(s), {} conflit(s)", self.author, r.added, r.changed, r.conflicts))
    }
}

/// What receiving a share did to one investigation.
#[derive(Debug, Clone, Serialize)]
pub struct Received {
    pub investigation: Uuid,
    pub title: String,
    pub outcome: Outcome,
    /// Items that were not here before.
    pub added: usize,
    /// Items that came back changed.
    pub changed: usize,
    /// Items both sides changed in the same place: they wait for a choice.
    pub conflicts: usize,
    /// Items that are not there anymore.
    pub removed: usize,
    /// One's own copy, apart from the original.
    pub copy: bool,
    /// The file was a backup.
    pub backup: bool,
    /// The place it held is this device's from now on (or was already).
    pub restored: bool,
    /// This vault's role in the investigation now (none: it only reads).
    pub role: Option<Role>,
}

/// An investigation to take from a file. `update`: the copy of it that takes what is new, rather
/// than another copy.
#[derive(Debug, Clone, PartialEq, Deserialize)]
pub struct Pick {
    pub investigation: Uuid,
    #[serde(default)]
    pub update: Option<Uuid>,
}

/// An investigation in a file someone opened.
#[derive(Debug, Clone, Serialize)]
pub struct Offer {
    pub investigation: Uuid,
    pub title: String,
    pub items: usize,
    /// This account is in it: it comes as it is. Otherwise it becomes one's own copy.
    pub member: bool,
    /// Already in this vault.
    pub known: bool,
    pub backup: bool,
    /// The copies of it made here before.
    pub copies: Vec<OfferedCopy>,
}

#[derive(Debug, Clone, Serialize)]
pub struct OfferedCopy {
    pub investigation: Uuid,
    pub title: String,
}

/// Where to write a file before it takes its name, so that a failure leaves the one there alone.
pub(super) fn beside(dest: &Path) -> Result<PathBuf> {
    let dir = dest.parent().ok_or_else(|| Error::Invalid("chemin".into()))?;
    Ok(dir.join(format!(".hush-{}.tmp", super::hex(&crypto::random_bytes::<8>()))))
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Place {
    Live(Id),
    Trash(Id),
    Gone,
}

impl Place {
    fn of(t: &Tree, u: &Uuid) -> Self {
        if let Some(id) = t.items.get(u) {
            Place::Live(*id)
        } else if let Some(id) = t.trash.get(u) {
            Place::Trash(*id)
        } else {
            Place::Gone
        }
    }

    fn id(self) -> Option<Id> {
        match self {
            Place::Live(i) | Place::Trash(i) => Some(i),
            Place::Gone => None,
        }
    }
}

impl Vault {
    /// Writes one investigation with its whole history into a new file at `dest`, locked by a
    /// one-time code which is returned. The vault itself is not touched.
    /// In manual mode the file holds what is validated, never the drafts.
    pub fn share(&mut self, inv: Uuid, dest: &Path, kdf: KdfParams) -> Result<String> {
        self.share_many(&[inv], dest, kdf)
    }

    /// The same with several investigations: one file, one code.
    pub fn share_many(&mut self, invs: &[Uuid], dest: &Path, kdf: KdfParams) -> Result<String> {
        let each: Vec<_> = invs.iter().map(|inv| (*inv, self.lines(*inv).map(|l| l.ready))).collect();
        self.write_share(&each, dest, kdf)
    }

    /// One investigation, up to the version `at` (none: the current one).
    pub(super) fn share_at(&mut self, inv: Uuid, at: Option<Id>, dest: &Path, kdf: KdfParams) -> Result<String> {
        self.write_share(&[(inv, at)], dest, kdf)
    }

    fn write_share(&mut self, invs: &[(Uuid, Option<Id>)], dest: &Path, kdf: KdfParams) -> Result<String> {
        self.not_this_file(dest)?;
        if invs.is_empty() {
            return Err(Error::Invalid("choisis au moins un projet".into()));
        }
        self.save()?;
        let code = new_code();
        let tmp = beside(dest)?;
        let result = (|| -> Result<()> {
            // a share carries no identity of its own: only the investigations and their signed versions
            let opts = CreateOptions { name: "Partage".into(), credentials: Some(Credentials::password(code.clone())), kdf, author: self.author.clone() };
            let mut pkg = Vault::create_inner(&tmp, opts, None, flags::SHARE)?;
            for (inv, at) in invs {
                let mut r = self.root.investigations.get(inv).cloned().ok_or_else(|| Error::NotFound("projet".into()))?;
                if let Some(id) = at {
                    // the title and status of that version: the current ones may be drafts
                    let t = self.tree_at(*inv, *id)?;
                    r.head = *id;
                    r.title = t.title;
                    r.status = t.status;
                }
                self.pack(&mut pkg, *inv, r, false)?;
            }
            pkg.write_root()?;
            drop(pkg);
            Ok(std::fs::rename(&tmp, dest)?)
        })();
        if let Err(e) = result {
            let _ = std::fs::remove_file(&tmp);
            return Err(e);
        }
        Ok(code)
    }

    pub(super) fn not_this_file(&self, dest: &Path) -> Result<()> {
        match (dest.canonicalize(), self.path().canonicalize()) {
            (Ok(a), Ok(b)) if a == b => Err(Error::Invalid("choisis un autre nom : c'est le fichier du coffre ouvert".into())),
            _ => Ok(()),
        }
    }

    /// Copies an investigation, with its history and its decisions, into a file being made.
    /// `mine`: a backup, which also remembers what was sent and what is a draft.
    pub(super) fn pack(&mut self, pkg: &mut Vault, inv: Uuid, r: InvRef, mine: bool) -> Result<()> {
        // The investigation keeps its key, so every copy holds the same objects.
        // One from an unencrypted vault gets a key here: the file made is always encrypted.
        let entries = match self.keyring.get(&inv) {
            Some(e) => e.clone(),
            None => vec![KeyEntry { epoch: 0, key: B64.encode(crypto::random_key().as_ref()), extra: Default::default() }],
        };
        let latest = entries.iter().max_by_key(|k| k.epoch).ok_or_else(|| Error::Corrupt("trousseau vide".into()))?;
        pkg.inv_codecs.insert(inv, Codec::sealed(&*decode_key(&latest.key)?, "enquete"));
        pkg.keyring.insert(inv, entries);
        pkg.keyring_dirty = true;
        let map = pkg.import_history(self, inv, inv, r.head)?;
        let tags = r.tags.iter().filter_map(|(n, id)| map.get(id).map(|m| (n.clone(), *m))).collect();
        // the decisions travel with the versions: who is in, with which role
        let log = match r.log {
            Some(id) => {
                let decisions: Vec<Decision> = self.get_json(id, kind::LOG)?;
                Some(pkg.put_json(Some(inv), kind::LOG, &decisions)?)
            }
            None => None,
        };
        let lines = r.lines.filter(|_| mine).and_then(|l| moved_lines(&l, &map));
        // whose copy it is shows in its versions already; what was merged where is one's own business
        let copy_of = r.copy_of.map(|c| CopyOf {
            merged: c.merged.into_iter().filter(|_| mine).filter_map(|(u, t)| map.get(&t.version).map(|v| (u, Taken { version: *v, ..t }))).collect(),
            ..c
        });
        pkg.root.investigations.insert(inv, InvRef { head: map[&r.head], title: r.title, status: r.status, tags, log, lines, copy_of, cards: None, extra: Default::default() });
        pkg.root_dirty = true;
        Ok(())
    }

    /// Opens a share, a backup or any vault with its code or password and brings its investigations
    /// in. Where this account is a member, it is the same investigation: added, or merged with what
    /// is here (from a backup, one's place comes too). Elsewhere it becomes one's own copy (copy.rs).
    pub fn receive(&mut self, src: &Path, code: &str) -> Result<Vec<Received>> {
        self.receive_only(src, code, None, false)
    }

    /// The same, for the investigations chosen.
    pub fn receive_picked(&mut self, src: &Path, code: &str, picks: &[Pick]) -> Result<Vec<Received>> {
        self.take_from(src, code, Some(picks), false)
    }

    /// What a file holds, and what would become of it here. Changes nothing.
    pub fn look_into(&mut self, src: &Path, code: &str) -> Result<Vec<Offer>> {
        let mut pkg = self.open_received(src, code)?;
        self.ensure_identity()?;
        let mut out = Vec::new();
        for (inv, r) in pkg.root.investigations.clone() {
            let known = self.root.investigations.contains_key(&inv);
            let copies = self.root.investigations.iter().filter(|(_, x)| x.copy_of.as_ref().is_some_and(|c| c.origins.first() == Some(&inv)));
            let copies = copies.map(|(u, x)| OfferedCopy { investigation: *u, title: x.title.clone() }).collect();
            out.push(Offer {
                investigation: inv,
                items: pkg.tree_at(inv, r.head)?.items.len(),
                title: r.title,
                member: self.is_mine(&mut pkg, inv)?,
                known,
                backup: pkg.root.places.contains_key(&inv),
                copies,
            });
        }
        out.sort_by_key(|o| o.title.to_lowercase());
        Ok(out)
    }

    fn open_received(&self, src: &Path, code: &str) -> Result<Vault> {
        if let (Ok(a), Ok(b)) = (src.canonicalize(), self.path().canonicalize()) {
            if a == b {
                return Err(Error::Invalid("c'est le coffre déjà ouvert".into()));
            }
        }
        match Vault::open(src, Unlock::Credentials(Credentials::password(code)), self.author.clone()) {
            Err(Error::BadCredentials) => Vault::open(src, Unlock::Credentials(Credentials::password(normalize_code(code))), self.author.clone()),
            other => other,
        }
    }

    /// Whether this account is in an investigation of a file, by what both sides know: the file may
    /// say that it was let in, or this vault that it was put out since.
    fn is_mine(&mut self, pkg: &mut Vault, inv: Uuid) -> Result<bool> {
        let mut keys = self.possible_keys(inv);
        if let Some(k) = pkg.root.places.get(&inv) {
            keys.push(super::sign::key_of_seed(&k.secret)?);
        }
        let g = if self.root.investigations.contains_key(&inv) {
            let mut log = self.decisions(inv)?;
            for d in pkg.decisions(inv)? {
                if !log.contains(&d) {
                    log.push(d);
                }
            }
            let first = if log.iter().any(|d| matches!(d.act, Act::Genesis { .. })) { vec![] } else { self.implicit(inv)? };
            super::replay(inv, &log, &first, self.now())
        } else {
            pkg.governance(inv)?
        };
        // from before signatures: nobody can tell who is in it
        Ok(g.open || keys.iter().any(|k| g.role(k).is_some()))
    }

    /// The same, keeping only one investigation from the package. `hold`: in manual mode, what
    /// comes waits to be taken in (sync does this; a file someone chose to open is taken in at once).
    pub(super) fn receive_only(&mut self, src: &Path, code: &str, only: Option<Uuid>, hold: bool) -> Result<Vec<Received>> {
        let picks = only.map(|investigation| vec![Pick { investigation, update: None }]);
        self.take_from(src, code, picks.as_deref(), hold)
    }

    fn take_from(&mut self, src: &Path, code: &str, picks: Option<&[Pick]>, hold: bool) -> Result<Vec<Received>> {
        let mut pkg = self.open_received(src, code)?;
        self.save()?;
        self.ensure_identity()?;
        let mut out = Vec::new();
        let incoming: Vec<(Uuid, InvRef)> = pkg.root.investigations.iter().map(|(u, r)| (*u, r.clone())).collect();
        for (inv, r) in incoming {
            let pick = picks.map(|p| p.iter().find(|p| p.investigation == inv));
            if pick == Some(None) {
                continue;
            }
            // sync is between members: it never makes copies
            if !hold && !self.is_mine(&mut pkg, inv)? {
                out.push(match pick.flatten().and_then(|p| p.update) {
                    Some(copy) => self.update_copy(&mut pkg, inv, r.head, copy)?,
                    None => self.fork(&mut pkg, inv, r)?,
                });
                continue;
            }
            let known = self.root.investigations.contains_key(&inv);
            if !self.inv_codecs.contains_key(&inv) {
                if self.is_plain() {
                    self.inv_codecs.insert(inv, Codec::Plain);
                } else {
                    // take the investigation's own key, so this copy and the others share objects
                    let entries = match pkg.keyring.get(&inv) {
                        Some(e) => e.clone(),
                        None => vec![KeyEntry { epoch: 0, key: B64.encode(crypto::random_key().as_ref()), extra: Default::default() }],
                    };
                    let latest =
                        entries.iter().max_by_key(|k| k.epoch).ok_or_else(|| Error::Corrupt("trousseau vide".into()))?;
                    self.inv_codecs.insert(inv, Codec::sealed(&*decode_key(&latest.key)?, "enquete"));
                    self.keyring.insert(inv, entries);
                    self.keyring_dirty = true;
                }
            }
            let their_log: Vec<Decision> = match r.log {
                Some(id) => pkg.get_json(id, kind::LOG)?,
                None => vec![],
            };
            let map = self.import_history(&mut pkg, inv, inv, r.head)?;
            let theirs = map[&r.head];
            let tags: Vec<(String, Id)> = r.tags.iter().filter_map(|(n, id)| map.get(id).map(|m| (n.clone(), *m))).collect();
            // sync (`hold`) never gives a place: only a file someone chose to open does
            let kept = pkg.root.places.get(&inv).filter(|_| !hold).cloned();
            let mut restored = false;
            let mut received = if known {
                // the decisions first: a version is judged by who is in now
                self.merge_log(inv, their_log)?;
                if let Some(k) = &kept {
                    restored = self.take_place(inv, k)?;
                }
                let ours = self.root.investigations[&inv].head;
                self.check_incoming(inv, theirs, Some(ours))?;
                match self.lines(inv) {
                    Some(_) if hold => self.hold(inv, theirs)?,
                    // one's own work, drafts included: it stays a draft
                    Some(_) if restored => self.merge_into(inv, theirs)?,
                    Some(_) => self.take_in(inv, theirs)?,
                    None => self.merge_into(inv, theirs)?,
                }
            } else {
                let tree = self.tree_at(inv, theirs)?;
                self.root.investigations.insert(
                    inv,
                    InvRef { head: theirs, title: tree.title.clone(), status: tree.status, tags: Default::default(), log: None, lines: None, cards: None, copy_of: None, extra: Default::default() },
                );
                self.merge_log(inv, their_log)?;
                if let Err(e) = self.check_incoming(inv, theirs, None) {
                    self.root.investigations.remove(&inv);
                    self.govs.remove(&inv);
                    return Err(e);
                }
                self.work.remove(&inv);
                self.root_dirty = true;
                if let Some(k) = &kept {
                    restored = self.take_place(inv, k)?;
                }
                if let Some(l) = r.lines.as_ref().filter(|_| restored).and_then(|l| moved_lines(l, &map)) {
                    self.root.investigations.get_mut(&inv).unwrap().lines = Some(l);
                }
                Received {
                    investigation: inv,
                    title: tree.title,
                    outcome: Outcome::New,
                    added: tree.items.len(),
                    changed: 0,
                    conflicts: tree.conflicts.len(),
                    removed: 0,
                    backup: false,
                    restored: false,
                    copy: false,
                    role: None,
                }
            };
            if let Some(mut c) = r.copy_of {
                c.merged = c.merged.into_iter().filter_map(|(u, t)| map.get(&t.version).map(|v| (u, Taken { version: *v, ..t }))).collect();
                if let Some(ir) = self.root.investigations.get_mut(&inv) {
                    ir.copy_of.get_or_insert(c);
                }
            }
            // brought back by the account's key alone: it signs with it from now on
            if self.my_role(inv)?.is_none() && self.persona(inv).is_none() {
                let g = self.governance(inv)?;
                if self.possible_keys(inv).iter().any(|k| g.role(k).is_some()) {
                    self.ensure_persona(inv)?;
                }
            }
            received.backup = kept.is_some();
            received.restored = restored;
            received.role = self.my_role(inv)?;
            if let Some(ir) = self.root.investigations.get_mut(&inv) {
                for (n, id) in tags {
                    ir.tags.entry(n).or_insert(id);
                }
            }
            out.push(received);
        }
        self.write_root()?;
        Ok(out)
    }

    /// Settles a conflict: keep this copy's version of the item, or take the other one.
    pub fn resolve_conflict(&mut self, inv: Uuid, item: Uuid, take_theirs: bool) -> Result<()> {
        let w = self.edit(inv)?;
        let pos = w.tree.conflicts.iter().position(|c| c.item == item).ok_or_else(|| Error::NotFound("conflit".into()))?;
        let c = w.tree.conflicts.remove(pos);
        if take_theirs {
            match w.tree.trash.get_mut(&item) {
                Some(slot) => *slot = c.theirs,
                None => {
                    w.tree.items.insert(item, c.theirs);
                }
            }
        }
        w.actions.push(act("resolve", Some(item), if take_theirs { "theirs" } else { "ours" }));
        Ok(())
    }

    /// The two versions of a conflicting item: (this copy's, the other one).
    pub fn conflict_items(&mut self, inv: Uuid, item: Uuid) -> Result<(Item, Item)> {
        let c = self
            .load(inv)?
            .tree
            .conflicts
            .iter()
            .find(|c| c.item == item)
            .cloned()
            .ok_or_else(|| Error::NotFound("conflit".into()))?;
        Ok((self.get_json(c.ours, kind::ITEM)?, self.get_json(c.theirs, kind::ITEM)?))
    }

    // ── copying history between files ────────────────────────────────────────

    /// Copies every version reachable from `head` (and all they point to) from `src`.
    /// Returns the old id → new id of each object. With the same investigation key on both
    /// sides the ids do not change and objects already here are not read again.
    pub(super) fn import_history(&mut self, src: &mut Vault, inv: Uuid, to: Uuid, head: Id) -> Result<HashMap<Id, Id>> {
        // further back, a copy has the versions of its original
        if src.get_json::<Version>(head, kind::VERSION)?.investigation != inv {
            return Err(Error::Corrupt("une version appartient à un autre projet".into()));
        }
        self.import_versions(src, inv, to, &[head])
    }

    pub(super) fn import_versions(&mut self, src: &mut Vault, inv: Uuid, to: Uuid, heads: &[Id]) -> Result<HashMap<Id, Id>> {
        let probe = b"hush: same key?";
        let same = self.codec(Some(to))?.id(0, probe) == src.codec(Some(inv))?.id(0, probe);
        let mut map = HashMap::new();
        // versions, parents before children, without recursion (histories can be long)
        let mut order = Vec::new();
        let mut seen = HashSet::new();
        let mut stack: Vec<_> = heads.iter().map(|h| (*h, false)).collect();
        while let Some((id, expanded)) = stack.pop() {
            if expanded {
                order.push(id);
                continue;
            }
            if !seen.insert(id) {
                continue;
            }
            if same && self.has(id, to) {
                map.insert(id, id);
                continue;
            }
            let v: Version = src.get_json(id, kind::VERSION)?;
            stack.push((id, true));
            for p in v.parents.iter().rev() {
                if !seen.contains(p) {
                    stack.push((*p, false));
                }
            }
        }
        for id in order {
            self.copy_object(Some(src), inv, to, id, &mut map, same)?;
        }
        Ok(map)
    }

    fn has(&self, id: Id, inv: Uuid) -> bool {
        self.table.get(&id).is_some_and(|l| l.scope == Some(inv))
    }

    /// Copies an object and what it points to, from an investigation of `src` (none: of this vault).
    pub(super) fn copy_object(&mut self, mut src: Option<&mut Vault>, inv: Uuid, to: Uuid, id: Id, map: &mut HashMap<Id, Id>, same: bool) -> Result<Id> {
        if let Some(n) = map.get(&id) {
            return Ok(*n);
        }
        if same && self.has(id, to) {
            map.insert(id, id);
            return Ok(id);
        }
        let (k, data) = match src.as_deref_mut() {
            Some(s) => s.get(id)?,
            None => self.get(id)?,
        };
        // what it cannot do without
        let needed: Vec<Id> = match k {
            kind::CHUNK => vec![],
            kind::FILE => serde_json::from_slice::<FileObj>(&data)?.chunks,
            kind::ITEM => serde_json::from_slice::<Item>(&data)?.file.map(|f| f.id).into_iter().collect(),
            kind::TREE => {
                let t: Tree = serde_json::from_slice(&data)?;
                let items = t.items.values().chain(t.trash.values()).copied();
                items.chain(t.conflicts.iter().flat_map(|c| [c.ours, c.theirs])).collect()
            }
            kind::VERSION => {
                let v: Version = serde_json::from_slice(&data)?;
                std::iter::once(v.tree).chain(v.parents).collect()
            }
            other => return Err(Error::Corrupt(format!("objet inattendu dans un projet ({other})"))),
        };
        for i in needed {
            self.copy_object(src.as_deref_mut(), inv, to, i, map, same)?;
        }
        let mut bytes = data;
        if k != kind::CHUNK {
            // and what fields unknown here point to: without it the copy would be incomplete
            for (at, i) in quoted_ids(&bytes) {
                if !map.contains_key(&i) && !src.as_deref().unwrap_or(self).has(i, inv) {
                    continue;
                }
                let new = self.copy_object(src.as_deref_mut(), inv, to, i, map, same)?;
                // only the ids change: written again from the structs, an object from a newer version
                // would get another order, so another id, and the copies would no longer share a history
                bytes[at..at + 64].copy_from_slice(new.hex().as_bytes());
            }
        }
        let new = self.put(Some(to), k, &bytes)?;
        map.insert(id, new);
        Ok(new)
    }

    // ── merging ──────────────────────────────────────────────────────────────

    pub(super) fn ancestors(&mut self, start: Id) -> Result<HashSet<Id>> {
        let mut seen = HashSet::new();
        let mut queue = VecDeque::from([start]);
        while let Some(id) = queue.pop_front() {
            if seen.insert(id) {
                let v: Version = self.get_json(id, kind::VERSION)?;
                queue.extend(v.parents);
            }
        }
        Ok(seen)
    }

    pub(super) fn merge_into(&mut self, inv: Uuid, theirs: Id) -> Result<Received> {
        let ours = self.root.investigations.get(&inv).ok_or_else(|| Error::NotFound("projet".into()))?.head;
        let j = self.join(inv, ours, theirs)?;
        match j.received.outcome {
            Outcome::FastForward => self.move_head(inv, theirs)?,
            Outcome::Merged => {
                let action = j.action();
                let w = self.load(inv)?;
                w.tree = j.tree;
                w.actions.push(action);
                self.commit_inv(inv, VersionKind::Merge, format!("fusion avec {}", j.author), Some(theirs))?;
            }
            _ => {}
        }
        Ok(j.received)
    }

    /// Makes a version the current one.
    pub(super) fn move_head(&mut self, inv: Uuid, to: Id) -> Result<()> {
        let t = self.tree_at(inv, to)?;
        let r = self.root.investigations.get_mut(&inv).ok_or_else(|| Error::NotFound("projet".into()))?;
        r.head = to;
        r.title = t.title;
        r.status = t.status;
        self.work.remove(&inv);
        self.root_dirty = true;
        Ok(())
    }

    /// What `ours` becomes with `theirs` in it. Writes no version and moves nothing.
    pub(super) fn join(&mut self, inv: Uuid, ours: Id, theirs: Id) -> Result<Join> {
        let mine = self.ancestors(ours)?;
        let o = self.tree_at(inv, ours)?;
        let author = self.get_json::<Version>(theirs, kind::VERSION)?.author;
        let report = |outcome, t: &Tree, o: &Tree, conflicts| Received {
            investigation: inv,
            title: t.title.clone(),
            outcome,
            added: t.items.keys().filter(|u| !o.items.contains_key(u)).count(),
            changed: t.items.iter().filter(|(u, id)| o.items.get(u).is_some_and(|x| x != *id)).count(),
            conflicts,
            removed: o.items.keys().filter(|u| !t.items.contains_key(u)).count(),
            backup: false,
            restored: false,
            copy: false,
            role: None,
        };
        if mine.contains(&theirs) {
            return Ok(Join { received: report(Outcome::UpToDate, &o, &o, 0), tree: o, author });
        }
        let other = self.ancestors(theirs)?;
        let mut t = self.tree_at(inv, theirs)?;
        if t.uuid != inv {
            // the original, taken into a copy: its members are not in the copy
            t.members.clear();
        }
        // a reader writes nothing: what only its copy has is its own merges, which add nothing
        let reader = self.my_role(inv)? == Some(Role::Reader) && !self.governance(inv)?.open;
        if other.contains(&ours) || reader {
            // only they changed: move forward
            return Ok(Join { received: report(Outcome::FastForward, &t, &o, 0), tree: t, author });
        }
        // the closest version both have
        let mut base = None;
        let mut queue = VecDeque::from([theirs]);
        let mut seen = HashSet::new();
        while let Some(id) = queue.pop_front() {
            if !seen.insert(id) {
                continue;
            }
            if mine.contains(&id) {
                base = Some(id);
                break;
            }
            let v: Version = self.get_json(id, kind::VERSION)?;
            queue.extend(v.parents);
        }
        let b = match base {
            Some(id) => self.tree_at(inv, id)?,
            None => Tree { items: Default::default(), trash: Default::default(), links: vec![], layout: Default::default(), board: Default::default(), conflicts: vec![], members: vec![], extra: Default::default(), ..o.clone() },
        };
        let (merged, conflicts) = self.merge_trees(inv, &b, &o, &t, &author)?;
        Ok(Join { received: report(Outcome::Merged, &merged, &o, conflicts), tree: merged, author })
    }

    pub(super) fn merge_trees(&mut self, inv: Uuid, b: &Tree, o: &Tree, t: &Tree, author: &str) -> Result<(Tree, usize)> {
        let mut m = o.clone();
        m.title = pick3(&b.title, &o.title, &t.title);
        m.status = pick3(&b.status, &o.status, &t.status);
        m.summary = pick3(&b.summary, &o.summary, &t.summary);
        m.tags = pick3(&b.tags, &o.tags, &t.tags);
        m.members = super::sign::merge_members(&o.members, &t.members);
        m.extra = merge_tables(&b.extra, &o.extra, &t.extra);

        let mut conflicts: Vec<Conflict> = Vec::new();
        let all: BTreeSet<Uuid> =
            [b, o, t].iter().flat_map(|x| x.items.keys().chain(x.trash.keys()).copied().collect::<Vec<_>>()).collect();
        for u in all {
            let (pb, po, pt) = (Place::of(b, &u), Place::of(o, &u), Place::of(t, &u));
            let place = if po == pt || pt == pb {
                po
            } else if po == pb {
                pt
            } else {
                match (po.id(), pt.id()) {
                    (Some(io), Some(it)) => {
                        let live = matches!(po, Place::Live(_)) || matches!(pt, Place::Live(_));
                        let id = if io == it {
                            io
                        } else {
                            let ib = match pb.id() {
                                Some(x) => Some(self.get_json::<Item>(x, kind::ITEM)?),
                                None => None,
                            };
                            let (io_item, it_item) = (self.get_json::<Item>(io, kind::ITEM)?, self.get_json::<Item>(it, kind::ITEM)?);
                            let (ours, theirs, fields) = merge_item(ib.as_ref(), &io_item, &it_item)?;
                            let mo = self.put_json(Some(inv), kind::ITEM, &ours)?;
                            if !fields.is_empty() {
                                let mt = self.put_json(Some(inv), kind::ITEM, &theirs)?;
                                conflicts.push(Conflict { item: u, ours: mo, theirs: mt, theirs_author: author.into(), fields, extra: Default::default() });
                            }
                            mo
                        };
                        if live {
                            Place::Live(id)
                        } else {
                            Place::Trash(id)
                        }
                    }
                    (Some(_), None) => po,
                    (None, _) => pt,
                }
            };
            m.items.remove(&u);
            m.trash.remove(&u);
            match place {
                Place::Live(id) => {
                    m.items.insert(u, id);
                }
                Place::Trash(id) => {
                    m.trash.insert(u, id);
                }
                Place::Gone => {}
            }
        }

        // arrows: what either side added stays, what either side removed goes
        let mut links: Vec<Link> = o.links.iter().filter(|l| t.links.contains(l) || !b.links.contains(l)).cloned().collect();
        links.extend(t.links.iter().filter(|l| !o.links.contains(l) && !b.links.contains(l)).cloned());
        let mut pairs = HashSet::new();
        let known = |u: &Uuid| m.items.contains_key(u) || m.trash.contains_key(u);
        links.retain(|l| known(&l.from) && known(&l.to) && pairs.insert((l.from, l.to)));
        // an arrow on both sides: what this version does not know of it, from the side that changed it
        let none = Extra::new();
        let same = |x: &Tree, l: &Link| x.links.iter().find(|k| k.from == l.from && k.to == l.to).map(|k| k.extra.clone());
        for l in &mut links {
            if let (Some(eo), Some(et)) = (same(o, l), same(t, l)) {
                l.extra = merge_extra(&same(b, l).unwrap_or(none.clone()), &eo, &et);
            }
        }
        m.links = links;

        let cards: BTreeSet<Uuid> = b.layout.keys().chain(o.layout.keys()).chain(t.layout.keys()).copied().collect();
        m.layout.clear();
        for u in cards {
            if !known(&u) {
                continue;
            }
            if let Some(p) = pick3(&b.layout.get(&u), &o.layout.get(&u), &t.layout.get(&u)) {
                m.layout.insert(u, p.clone());
            }
        }

        // the board, element by element: the side that changed an element wins, and a removal counts as a change
        let ids: BTreeSet<String> = b.board.keys().chain(o.board.keys()).chain(t.board.keys()).cloned().collect();
        m.board.clear();
        for id in ids {
            if let Some(e) = pick3(&b.board.get(&id), &o.board.get(&id), &t.board.get(&id)) {
                m.board.insert(id, e.clone());
            }
        }

        // conflicts still open on either side, then the new ones (which replace older ones)
        let mut all_conflicts: Vec<Conflict> = Vec::new();
        for c in o.conflicts.iter().chain(t.conflicts.iter()) {
            if !all_conflicts.iter().any(|x| x.item == c.item) && !conflicts.iter().any(|x| x.item == c.item) {
                all_conflicts.push(c.clone());
            }
        }
        let n = conflicts.len();
        all_conflicts.extend(conflicts);
        all_conflicts.retain(|c| known(&c.item));
        m.conflicts = all_conflicts;
        Ok((m, n))
    }
}

/// The JSON strings that are exactly an object id, and where their 64 digits start.
pub(super) fn quoted_ids(json: &[u8]) -> Vec<(usize, Id)> {
    let mut out = Vec::new();
    let mut i = 0;
    while i + 66 <= json.len() {
        if json[i] == b'"' && json[i + 65] == b'"' {
            if let Some(id) = std::str::from_utf8(&json[i + 1..i + 65]).ok().and_then(|s| s.parse().ok()) {
                out.push((i + 1, id));
                i += 66;
                continue;
            }
        }
        i += 1;
    }
    out
}

/// The free details of an item, three ways, name by name. A name only one side changed (added,
/// changed or removed) takes that side; a name both changed differently is a conflict, named after
/// the detail. Order: that of the only side that moved them, else ours; then the other's own names.
fn merge_fields(b: Option<&Value>, o: Option<&Value>, t: Option<&Value>) -> Result<(Vec<Field>, Vec<Field>, Vec<String>)> {
    let list = |v: Option<&Value>| -> Result<Vec<Field>> {
        Ok(match v {
            Some(v) => serde_json::from_value(v.clone())?,
            None => vec![],
        })
    };
    let (lb, lo, lt) = (list(b)?, list(o)?, list(t)?);
    let extra = |l: &[Field], n: &str| {
        l.iter().find(|f| f.name.eq_ignore_ascii_case(n)).map(|f| f.extra.clone()).unwrap_or_default()
    };
    let get = |l: &[Field], n: &str| l.iter().find(|f| f.name.eq_ignore_ascii_case(n)).map(|f| f.value.clone());
    let moved = |l: &[Field]| {
        let shared = |x: &[Field], y: &[Field]| -> Vec<String> {
            x.iter().map(|f| f.name.to_ascii_lowercase()).filter(|n| get(y, n).is_some()).collect()
        };
        shared(l, &lb) != shared(&lb, l)
    };
    let (first, then) = if moved(&lt) && !moved(&lo) { (&lt, &lo) } else { (&lo, &lt) };
    let mut names: Vec<String> = Vec::new();
    for f in first.iter().chain(then.iter()).chain(lb.iter()) {
        if !names.iter().any(|n| n.eq_ignore_ascii_case(&f.name)) {
            names.push(f.name.clone());
        }
    }
    let (mut ours, mut theirs, mut clash) = (Vec::new(), Vec::new(), Vec::new());
    for n in names {
        let (vb, vo, vt) = (get(&lb, &n), get(&lo, &n), get(&lt, &n));
        let (a, z) = if vo == vt || vt == vb {
            (vo.clone(), vo)
        } else if vo == vb {
            (vt.clone(), vt)
        } else {
            clash.push(n.clone());
            (vo, vt)
        };
        let extra = merge_extra(&extra(&lb, &n), &extra(&lo, &n), &extra(&lt, &n));
        if let Some(v) = a {
            ours.push(Field { name: n.clone(), value: v, extra: extra.clone() });
        }
        if let Some(v) = z {
            theirs.push(Field { name: n, value: v, extra });
        }
    }
    Ok((ours, theirs, clash))
}

/// Field by field. Returns the item with our side on conflicting fields, the same with
/// theirs, and the names of those fields.
fn merge_item(b: Option<&Item>, o: &Item, t: &Item) -> Result<(Item, Item, Vec<String>)> {
    let to_map = |i: &Item| -> Result<serde_json::Map<String, Value>> {
        match serde_json::to_value(i)? {
            Value::Object(m) => Ok(m),
            _ => Err(Error::Corrupt("élément illisible".into())),
        }
    };
    let (mb, mo, mt) = (b.map(to_map).transpose()?.unwrap_or_default(), to_map(o)?, to_map(t)?);
    let keys: BTreeSet<&String> = mb.keys().chain(mo.keys()).chain(mt.keys()).collect();
    let (mut ours, mut theirs) = (serde_json::Map::new(), serde_json::Map::new());
    let mut fields = Vec::new();
    for k in keys {
        let (vb, vo, vt) = (mb.get(k), mo.get(k), mt.get(k));
        if k == "fields" && vo != vt && vt != vb && vo != vb {
            // both changed the details: merge them name by name
            let (fo, ft, clash) = merge_fields(vb, vo, vt)?;
            fields.extend(clash);
            for (m, v) in [(&mut ours, fo), (&mut theirs, ft)] {
                if !v.is_empty() {
                    m.insert(k.clone(), serde_json::to_value(v)?);
                }
            }
            continue;
        }
        let (a, z) = if vo == vt || vt == vb {
            (vo, vo)
        } else if vo == vb {
            (vt, vt)
        } else if k == "url_at" || k == "photo" {
            // where the link sits, or which picture is shown, is not worth a question
            (vo, vo)
        } else if k == "text" {
            // both wrote in the note: if each only added at the end, keep both additions
            let s = |v: Option<&Value>| v.and_then(|x| x.as_str()).unwrap_or("").to_string();
            let (sb, so, st) = (s(vb), s(vo), s(vt));
            if so.starts_with(&sb) && st.starts_with(&sb) {
                let joined = Value::String(format!("{so}{}", &st[sb.len()..]));
                ours.insert(k.clone(), joined.clone());
                theirs.insert(k.clone(), joined);
                continue;
            }
            fields.push(k.clone());
            (vo, vt)
        } else {
            fields.push(k.clone());
            (vo, vt)
        };
        if let Some(v) = a {
            ours.insert(k.clone(), v.clone());
        }
        if let Some(v) = z {
            theirs.insert(k.clone(), v.clone());
        }
    }
    Ok((serde_json::from_value(Value::Object(ours))?, serde_json::from_value(Value::Object(theirs))?, fields))
}
