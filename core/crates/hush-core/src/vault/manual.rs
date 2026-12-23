//! Manual mode: validate, send, take in, as one commits, pushes and pulls (docs/SYNC.md, §4 bis).
//!
//! An investigation in manual mode has three marks on its history:
//!
//! - the head: the draft. Every change is still recorded as it is made, so nothing is ever lost;
//! - `ready`: what this side validated. Validating writes ONE version on top of the last ready one,
//!   so the drafts in between (a note written then deleted) are not in its history;
//! - `published`: what this side sent. It is the only version other members are ever given.
//!
//! What members send waits in `inbox` until it is taken in. It then goes under this side's work,
//! which is put back on top: `published`, then `ready`, then the draft.

use std::collections::HashSet;
use std::path::Path;

use serde::Serialize;
use uuid::Uuid;

use super::share::{Join, Outcome, Received};
use super::sign::merge_members;
use super::{act, Diff, Vault, VersionInfo};
use crate::crypto::KdfParams;
use crate::error::{Error, Result};
use crate::id::Id;
use crate::model::*;

/// A version the others do not have yet.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Stage {
    Draft,
    Ready,
}

/// Which versions are sent, and which are validated.
pub(super) struct Stages(Option<(HashSet<Id>, HashSet<Id>)>);

impl Stages {
    pub fn of(&self, id: Id) -> Option<Stage> {
        let (sent, ready) = self.0.as_ref()?;
        if sent.contains(&id) {
            None
        } else if ready.contains(&id) {
            Some(Stage::Ready)
        } else {
            Some(Stage::Draft)
        }
    }
}

/// Something a member sent, waiting to be taken in.
#[derive(Debug, Clone, Serialize)]
pub struct Incoming {
    pub id: Id,
    /// What they did, newest first.
    pub versions: Vec<VersionInfo>,
    /// What taking it in would change here.
    pub diff: Diff,
    /// Items both sides changed in the same place.
    pub conflicts: usize,
}

/// Where an investigation stands in manual mode. Automatic: `manual` is false, the rest is empty.
#[derive(Debug, Clone, Default, Serialize)]
pub struct ManualStatus {
    pub manual: bool,
    /// How many things changed since the last validation.
    pub pending: usize,
    pub drafts: Diff,
    /// The title, status, summary or tags changed.
    pub info_changed: bool,
    /// Cards moved, or drawings changed.
    pub board_changed: bool,
    /// Validated, not sent yet, newest first.
    pub to_send: Vec<VersionInfo>,
    pub incoming: Vec<Incoming>,
}

impl Vault {
    pub(super) fn lines(&self, inv: Uuid) -> Option<Lines> {
        self.root.investigations.get(&inv)?.lines.clone()
    }

    fn need_lines(&self, inv: Uuid) -> Result<Lines> {
        self.lines(inv).ok_or_else(|| Error::Invalid("cette enquête se synchronise toute seule".into()))
    }

    fn set_lines(&mut self, inv: Uuid, l: Option<Lines>) -> Result<()> {
        self.root.investigations.get_mut(&inv).ok_or_else(|| Error::NotFound("enquête".into()))?.lines = l;
        self.root_dirty = true;
        Ok(())
    }

    fn head(&self, inv: Uuid) -> Result<Id> {
        Ok(self.root.investigations.get(&inv).ok_or_else(|| Error::NotFound("enquête".into()))?.head)
    }

    /// Turns manual mode on or off. On: everything up to now counts as sent, as it was automatic.
    /// Off: what waited is taken in, and what was not sent yet will be, drafts included.
    pub fn set_manual(&mut self, inv: Uuid, on: bool) -> Result<()> {
        self.save()?;
        match (on, self.lines(inv)) {
            (true, None) => {
                let head = self.head(inv)?;
                self.set_lines(inv, Some(Lines { published: head, ready: head, inbox: vec![], extra: Default::default() }))?;
            }
            (false, Some(l)) => {
                for t in l.inbox {
                    self.take_in(inv, t)?;
                }
                // one version for the drafts: their own history stays here
                let me = self.key_for(inv);
                if self.governance(inv)?.can(me.as_deref(), Role::Writer) && self.publishable(inv)?.is_some() {
                    self.write_ready(inv, "Changements en cours".into())?;
                }
                self.set_lines(inv, None)?;
            }
            _ => {}
        }
        self.write_root()
    }

    /// Validates the drafts: one version with a message, ready to be sent.
    pub fn validate(&mut self, inv: Uuid, message: &str) -> Result<Id> {
        self.require(inv, Role::Writer)?;
        let message = message.trim();
        if message.is_empty() {
            return Err(Error::Invalid("écris un message pour valider".into()));
        }
        self.save()?;
        let l = self.need_lines(inv)?;
        let settled = self.tree_at(inv, l.ready)?.conflicts;
        let open = self.investigation(inv)?.conflicts.iter().filter(|c| !settled.contains(c)).count();
        if open > 0 {
            return Err(Error::Invalid("tranche d'abord les conflits".into()));
        }
        if self.publishable(inv)?.is_none() {
            return Err(Error::Invalid("rien à valider".into()));
        }
        let id = self.write_ready(inv, message.into())?;
        self.write_root()?;
        Ok(id)
    }

    /// Marks what is validated as sent: members get it at their next session. Returns how many
    /// validations that makes.
    pub fn publish(&mut self, inv: Uuid) -> Result<usize> {
        self.save()?;
        let mut l = self.need_lines(inv)?;
        let n = self.own_versions(l.ready, l.published)?.len();
        if l.published != l.ready {
            self.require(inv, Role::Writer)?;
            l.published = l.ready;
            self.set_lines(inv, Some(l))?;
            self.write_root()?;
        }
        Ok(n)
    }

    /// Takes in what members sent.
    pub fn accept_incoming(&mut self, inv: Uuid) -> Result<Vec<Received>> {
        self.save()?;
        let mut out = Vec::new();
        for t in self.need_lines(inv)?.inbox {
            out.push(self.take_in(inv, t)?);
        }
        self.write_root()?;
        Ok(out)
    }

    pub fn manual_status(&mut self, inv: Uuid) -> Result<ManualStatus> {
        let Some(l) = self.lines(inv) else { return Ok(ManualStatus::default()) };
        let mut s = ManualStatus { manual: true, ..Default::default() };
        let ready = self.tree_at(inv, l.ready)?;
        let now = self.investigation(inv)?;
        if let Some(t) = without_drafts(&now, &ready) {
            s.drafts = self.diff_trees(&ready, &t)?;
            s.info_changed = (&t.title, t.status, &t.summary, &t.tags) != (&ready.title, ready.status, &ready.summary, &ready.tags);
            s.board_changed = t.layout != ready.layout || t.board != ready.board;
            let d = &s.drafts;
            let n = d.added.len() + d.removed.len() + d.changed.len() + d.links_added.len() + d.links_removed.len();
            // something the lists do not show (the trash emptied, a conflict settled) still counts
            s.pending = (n + s.info_changed as usize + s.board_changed as usize).max(1);
        }
        let mine = self.own_versions(l.ready, l.published)?;
        s.to_send = self.infos(mine)?;
        for id in l.inbox {
            let j = self.join(inv, l.published, id)?;
            let sent = self.tree_at(inv, l.published)?;
            let mut versions = self.own_versions(id, l.published)?;
            if versions.is_empty() {
                versions = vec![id];
            }
            let versions = self.infos(versions)?;
            s.incoming.push(Incoming { id, versions, diff: self.diff_trees(&sent, &j.tree)?, conflicts: j.received.conflicts });
        }
        Ok(s)
    }

    pub(super) fn stages(&mut self, inv: Uuid) -> Result<Stages> {
        Ok(Stages(match self.lines(inv) {
            Some(l) => Some((self.ancestors(l.published)?, self.ancestors(l.ready)?)),
            None => None,
        }))
    }

    // ── for sync ─────────────────────────────────────────────────────────────

    /// The copy members are given: in manual mode, only what was sent.
    pub(super) fn share_sent(&mut self, inv: Uuid, dest: &Path, kdf: KdfParams) -> Result<String> {
        self.publish_members(inv)?;
        let at = self.lines(inv).map(|l| l.published);
        self.share_at(inv, at, dest, kdf)
    }

    /// Who is in and at which address is not a draft: it goes out on its own.
    fn publish_members(&mut self, inv: Uuid) -> Result<()> {
        self.save()?;
        let Some(l) = self.lines(inv) else { return Ok(()) };
        let me = self.key_for(inv);
        if !self.governance(inv)?.can(me.as_deref(), Role::Writer) {
            return Ok(());
        }
        let mut t = self.tree_at(inv, l.published)?;
        let known = merge_members(&self.investigation(inv)?.members, &t.members);
        if known.iter().all(|m| t.members.contains(m)) {
            return Ok(());
        }
        t.members = known;
        let next = self.write_version(inv, &t, vec![l.published], VersionKind::Merge, "membres".into(), vec![act("member", None, "")])?;
        self.advance(inv, next)?;
        self.write_root()
    }

    /// Something came from a member: keep it for later, unless it changes nothing here.
    pub(super) fn hold(&mut self, inv: Uuid, theirs: Id) -> Result<Received> {
        let mut l = self.need_lines(inv)?;
        let mut j = self.join(inv, l.published, theirs)?;
        if j.received.outcome == Outcome::UpToDate {
            return Ok(j.received);
        }
        let sent = self.tree_at(inv, l.published)?;
        if same_content(&j.tree, &sent) {
            // a merge of what is already here, a new address: nothing to look at. A mere merge is
            // left aside, or two vaults would merge each other's merges for ever.
            if j.received.outcome == Outcome::FastForward || !self.own_versions(theirs, l.published)?.is_empty() {
                self.take_in(inv, theirs)?;
            }
            j.received.outcome = Outcome::UpToDate;
            return Ok(j.received);
        }
        let inside = self.ancestors(theirs)?;
        l.inbox.retain(|t| !inside.contains(t));
        let mut held = false;
        for t in l.inbox.clone() {
            held |= self.ancestors(t)?.contains(&theirs);
        }
        if held {
            // known already: not news
            j.received.outcome = Outcome::UpToDate;
            return Ok(j.received);
        }
        l.inbox.push(theirs);
        self.set_lines(inv, Some(l))?;
        j.received.outcome = Outcome::Held;
        Ok(j.received)
    }

    /// Puts a member's version under this side's work.
    pub(super) fn take_in(&mut self, inv: Uuid, theirs: Id) -> Result<Received> {
        let l = self.need_lines(inv)?;
        let j = self.join(inv, l.published, theirs)?;
        let next = self.write_join(inv, &j, l.published, theirs)?;
        let mut received = j.received;
        received.conflicts += self.advance(inv, next)?;
        let mut l = self.need_lines(inv)?;
        let inside = self.ancestors(l.published)?;
        l.inbox.retain(|t| !inside.contains(t) && *t != theirs);
        self.set_lines(inv, Some(l))?;
        Ok(received)
    }

    // ── internals ────────────────────────────────────────────────────────────

    /// The version a join makes: an existing one, or a merge.
    fn write_join(&mut self, inv: Uuid, j: &Join, ours: Id, theirs: Id) -> Result<Id> {
        match j.received.outcome {
            Outcome::UpToDate => Ok(ours),
            Outcome::FastForward => Ok(theirs),
            _ => self.write_version(inv, &j.tree, vec![ours, theirs], VersionKind::Merge, format!("fusion avec {}", j.author), vec![j.action()]),
        }
    }

    /// Moves `published` to `next`, then puts what is validated, then the draft, back on top.
    /// Returns the new conflicts between this side's unsent work and what came.
    fn advance(&mut self, inv: Uuid, next: Id) -> Result<usize> {
        let mut l = self.need_lines(inv)?;
        let head = self.head(inv)?;
        let mut conflicts = 0;
        let ready = if l.ready == l.published {
            next
        } else {
            let mut j = self.join(inv, l.ready, next)?;
            let (base, ours, new) = (self.tree_at(inv, l.published)?, self.tree_at(inv, l.ready)?, self.tree_at(inv, next)?);
            j.tree.members = members_on_top(&base.members, &ours.members, &new.members);
            conflicts += j.received.conflicts;
            self.write_join(inv, &j, l.ready, next)?
        };
        if head == l.ready {
            self.move_head(inv, ready)?;
        } else {
            let (base, draft, new) = (self.tree_at(inv, l.ready)?, self.tree_at(inv, head)?, self.tree_at(inv, ready)?);
            let author = self.get_json::<Version>(next, kind::VERSION)?.author;
            let (mut tree, n) = self.merge_trees(inv, &base, &draft, &new, &author)?;
            tree.members = members_on_top(&base.members, &draft.members, &new.members);
            conflicts += n;
            let id = if same_content(&tree, &new) && tree.trash == new.trash && tree.members == new.members {
                ready
            } else {
                self.write_version(inv, &tree, vec![head, ready], VersionKind::Merge, format!("fusion avec {author}"), vec![act("merge", None, &author)])?
            };
            self.move_head(inv, id)?;
        }
        l.published = next;
        l.ready = ready;
        self.set_lines(inv, Some(l))?;
        Ok(conflicts)
    }

    /// The draft as others may see it, or none if there is nothing to validate.
    fn publishable(&mut self, inv: Uuid) -> Result<Option<Tree>> {
        let l = self.need_lines(inv)?;
        let (now, ready) = (self.investigation(inv)?, self.tree_at(inv, l.ready)?);
        Ok(without_drafts(&now, &ready))
    }

    /// Writes the drafts as one version on top of `ready`.
    fn write_ready(&mut self, inv: Uuid, message: String) -> Result<Id> {
        self.ensure_persona(inv)?;
        let mut l = self.need_lines(inv)?;
        let ready = self.tree_at(inv, l.ready)?;
        let now = self.investigation(inv)?;
        let tree = without_drafts(&now, &ready).ok_or_else(|| Error::Invalid("rien à valider".into()))?;
        let d = self.diff_trees(&ready, &tree)?;
        let mut actions: Vec<Action> = Vec::new();
        actions.extend(d.added.iter().map(|i| act("add", Some(i.uuid), &i.title)));
        actions.extend(d.changed.iter().map(|c| act("edit", Some(c.after.uuid), &c.after.title)));
        actions.extend(d.removed.iter().map(|i| act("delete", Some(i.uuid), "")));
        actions.extend(d.links_added.iter().map(|k| act("link", Some(k.from), &k.label)));
        actions.extend(d.links_removed.iter().map(|k| act("unlink", Some(k.from), "")));
        if tree.title != ready.title {
            actions.push(act("rename", None, &tree.title));
        }
        if tree.status != ready.status {
            actions.push(act("status", None, tree.status.label()));
        }
        if tree.summary != ready.summary {
            actions.push(act("summary", None, ""));
        }
        if tree.tags != ready.tags {
            actions.push(act("tags", None, ""));
        }
        if tree.board != ready.board {
            actions.push(act("draw", None, ""));
        }
        if tree.layout != ready.layout {
            actions.push(act("move", None, ""));
        }
        let id = self.write_version(inv, &tree, vec![l.ready], VersionKind::Checkpoint, message, actions)?;
        // what stays here only (drafts in the trash) goes back on top
        let head = if now == tree {
            id
        } else {
            self.write_version(inv, &now, vec![id], VersionKind::Auto, String::new(), vec![act("trash", None, "")])?
        };
        self.move_head(inv, head)?;
        l.ready = id;
        self.set_lines(inv, Some(l))?;
        Ok(id)
    }

    /// The versions `of` holds and `not_in` does not, merges aside.
    fn own_versions(&mut self, of: Id, not_in: Id) -> Result<Vec<Id>> {
        if of == not_in {
            return Ok(vec![]);
        }
        let known = self.ancestors(not_in)?;
        let mut out = Vec::new();
        for id in self.ancestors(of)? {
            if !known.contains(&id) && self.get_json::<Version>(id, kind::VERSION)?.kind != VersionKind::Merge {
                out.push(id);
            }
        }
        Ok(out)
    }

    fn infos(&mut self, ids: Vec<Id>) -> Result<Vec<VersionInfo>> {
        let mut out = ids.into_iter().map(|id| self.version_info(id)).collect::<Result<Vec<_>>>()?;
        out.sort_by(|a, b| b.date.cmp(&a.date));
        Ok(out)
    }
}

/// `now` without what must stay here: things written then thrown away since `ready`. None if
/// nothing else changed (who the members are does not count: it goes out on its own).
fn without_drafts(now: &Tree, ready: &Tree) -> Option<Tree> {
    let mut t = now.clone();
    let before = |u: &Uuid| ready.items.get(u).or_else(|| ready.trash.get(u)).copied();
    t.trash = now.trash.keys().filter_map(|u| before(u).map(|id| (*u, id))).collect();
    let known = |t: &Tree, u: &Uuid| t.items.contains_key(u) || t.trash.contains_key(u);
    let links = std::mem::take(&mut t.links);
    t.links = links.into_iter().filter(|l| known(&t, &l.from) && known(&t, &l.to)).collect();
    let layout = std::mem::take(&mut t.layout);
    t.layout = layout.into_iter().filter(|(u, _)| known(&t, u)).collect();
    let conflicts = std::mem::take(&mut t.conflicts);
    t.conflicts = conflicts.into_iter().filter(|c| known(&t, &c.item)).collect();
    (!same_content(&t, ready)).then_some(t)
}

/// The same investigation, whoever its members are and in whatever order its lists are.
fn same_content(a: &Tree, b: &Tree) -> bool {
    a.links.len() == b.links.len()
        && a.links.iter().all(|l| b.links.contains(l))
        && a.conflicts.len() == b.conflicts.len()
        && a.conflicts.iter().all(|c| b.conflicts.contains(c))
        && Tree { members: vec![], links: vec![], conflicts: vec![], ..a.clone() }
            == Tree { members: vec![], links: vec![], conflicts: vec![], ..b.clone() }
}

/// The members in `new`, with what this side changed since `base` (someone let in, an address).
fn members_on_top(base: &[Member], ours: &[Member], new: &[Member]) -> Vec<Member> {
    let mut out = merge_members(new, ours);
    for m in ours.iter().filter(|m| !base.contains(m)) {
        if let Some(x) = out.iter_mut().find(|x| x.key == m.key) {
            *x = m.clone();
        }
    }
    out
}
