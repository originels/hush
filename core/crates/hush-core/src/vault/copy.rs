//! One's own copy of an investigation one is not in.
//!
//! Whoever has a file may do what they like with what it holds: opened by someone who is not a
//! member, the investigation becomes theirs, with a number, a key and members of its own. It keeps
//! the versions of the original, so that both can be merged later: the original into the copy
//! (a newer file), or the copy into the original, by someone who may write there.

use std::collections::{HashMap, HashSet};

use serde::Serialize;
use uuid::Uuid;

use super::share::{Outcome, Received};
use super::{act, Vault, Work};
use crate::error::{Error, Result};
use crate::id::Id;
use crate::model::*;

/// A copy that can go into the investigation it comes from.
#[derive(Debug, Clone, Serialize)]
pub struct CopyInfo {
    pub investigation: Uuid,
    /// The original, when it is in this vault and this account may write in it.
    pub into: Option<Uuid>,
    pub into_title: Option<String>,
    /// The copy changed since it was made or last merged.
    pub ahead: bool,
}

struct Merging {
    tree: Tree,
    report: Received,
    /// The version of the copy that goes in.
    from: Id,
    title: String,
}

impl Vault {
    /// Makes a copy of an investigation of `pkg`: this account owns it, and nobody else is in it.
    pub(super) fn fork(&mut self, pkg: &mut Vault, from: Uuid, r: InvRef) -> Result<Received> {
        pkg.check_incoming(from, r.head, None)?;
        let inv = self.new_scope();
        let done = self.fork_into(pkg, from, r, inv);
        if done.is_err() {
            self.root.investigations.remove(&inv);
            self.work.remove(&inv);
            self.govs.remove(&inv);
        }
        done
    }

    fn fork_into(&mut self, pkg: &mut Vault, from: Uuid, r: InvRef, inv: Uuid) -> Result<Received> {
        // before the investigation is there: an older key of this vault has nothing to hand over here
        self.ensure_persona(inv)?;
        let map = self.import_history(pkg, from, inv, r.head)?;
        let head = map[&r.head];
        let v: Version = self.get_json(head, kind::VERSION)?;
        let mut tree: Tree = self.get_json(v.tree, kind::TREE)?;
        tree.uuid = inv;
        tree.members.clear();
        let mut origins = vec![from];
        origins.extend(r.copy_of.into_iter().flat_map(|c| c.origins));
        let tags = r.tags.iter().filter_map(|(n, id)| map.get(id).map(|m| (n.clone(), *m))).collect();
        let copy_of = Some(CopyOf { origins, ..Default::default() });
        self.root.investigations.insert(
            inv,
            InvRef { head, title: tree.title.clone(), status: tree.status, tags, log: None, lines: None, cards: None, copy_of, extra: Default::default() },
        );
        let received = Received {
            investigation: inv,
            title: tree.title.clone(),
            outcome: Outcome::New,
            added: tree.items.len(),
            changed: 0,
            conflicts: tree.conflicts.len(),
            removed: 0,
            copy: true,
            backup: false,
            restored: false,
            role: Some(Role::Owner),
        };
        // the decisions first: from here on, this account is the only one in it
        self.genesis(inv)?;
        let actions = vec![act("fork", None, &tree.title)];
        self.work.insert(inv, Work { tree, head: Some(head), actions });
        self.commit_inv(inv, VersionKind::Auto, String::new(), None)?;
        Ok(received)
    }

    /// Takes what is new in the original into a copy made before.
    pub(super) fn update_copy(&mut self, pkg: &mut Vault, from: Uuid, head: Id, copy: Uuid) -> Result<Received> {
        let of = self.root.investigations.get(&copy).ok_or_else(|| Error::NotFound("projet".into()))?.copy_of.clone();
        if of.is_none_or(|c| c.origins.first() != Some(&from)) {
            return Err(not_from_there());
        }
        pkg.check_incoming(from, head, None)?;
        let map = self.import_history(pkg, from, copy, head)?;
        let mut r = self.merge_into(copy, map[&head])?;
        r.copy = true;
        r.role = self.my_role(copy)?;
        Ok(r)
    }

    /// The copies in this vault, and where each could go.
    pub fn copies(&mut self) -> Result<Vec<CopyInfo>> {
        let all: Vec<(Uuid, InvRef)> = self.root.investigations.iter().filter(|(_, r)| r.copy_of.is_some()).map(|(u, r)| (*u, r.clone())).collect();
        let mut out = Vec::new();
        for (investigation, r) in all {
            let of = r.copy_of.unwrap();
            let mut into = None;
            for o in &of.origins {
                if self.root.investigations.contains_key(o) && self.my_role(*o)? >= Some(Role::Writer) {
                    into = Some(*o);
                    break;
                }
            }
            let v: Version = self.get_json(r.head, kind::VERSION)?;
            let untouched = v.actions.iter().any(|a| a.op == "fork");
            let taken = into.is_some_and(|o| of.merged.get(&o).is_some_and(|t| t.version == r.head));
            let into_title = into.map(|o| self.root.investigations[&o].title.clone());
            out.push(CopyInfo { investigation, into, into_title, ahead: !untouched && !taken });
        }
        Ok(out)
    }

    /// What merging a copy into its original would do there.
    pub fn preview_merge(&mut self, copy: Uuid, into: Uuid) -> Result<Received> {
        Ok(self.merging(copy, into)?.report)
    }

    /// Merges a copy into its original: one version there, signed by this account. The copy stays.
    pub fn merge_copy(&mut self, copy: Uuid, into: Uuid) -> Result<Received> {
        let m = self.merging(copy, into)?;
        if m.report.outcome == Outcome::Merged {
            let w = self.edit(into)?;
            w.tree = m.tree;
            w.actions.push(act("merge_copy", None, &m.title));
            self.commit_inv(into, VersionKind::Merge, String::new(), None)?;
        }
        let at = self.now();
        if let Some(c) = self.root.investigations.get_mut(&copy).and_then(|r| r.copy_of.as_mut()) {
            c.merged.insert(into, Taken { version: m.from, at });
            self.root_dirty = true;
        }
        self.write_root()?;
        Ok(m.report)
    }

    fn merging(&mut self, copy: Uuid, into: Uuid) -> Result<Merging> {
        self.save()?;
        self.require(into, Role::Writer)?;
        let r = self.root.investigations.get(&copy).cloned().ok_or_else(|| Error::NotFound("projet".into()))?;
        let of = r.copy_of.ok_or_else(not_from_there)?;
        let base = self.last_common(r.head, into, of.merged.get(&into))?;
        let ours = self.investigation(into)?;
        // both trees as they would be written in the original, so that what is the same has the same id
        let mut map = HashMap::new();
        let mut read = |v: &mut Vault, id: Id| -> Result<Tree> {
            let ver: Version = v.get_json(id, kind::VERSION)?;
            let t = v.copy_object(None, copy, into, ver.tree, &mut map, false)?;
            let mut t: Tree = v.get_json(t, kind::TREE)?;
            // who is in it and what it is called stay the original's own
            t.members.clear();
            t.title = ours.title.clone();
            t.status = ours.status;
            Ok(t)
        };
        let b = read(self, base)?;
        let t = read(self, r.head)?;
        let author = self.author.clone();
        let (tree, conflicts) = self.merge_trees(into, &b, &ours, &t, &author)?;
        let report = Received {
            investigation: into,
            title: ours.title.clone(),
            outcome: if tree == ours { Outcome::UpToDate } else { Outcome::Merged },
            added: tree.items.keys().filter(|u| !ours.items.contains_key(u)).count(),
            changed: tree.items.iter().filter(|(u, id)| ours.items.get(u).is_some_and(|x| x != *id)).count(),
            conflicts,
            removed: ours.items.keys().filter(|u| !tree.items.contains_key(u)).count(),
            copy: false,
            backup: false,
            restored: false,
            role: self.my_role(into)?,
        };
        Ok(Merging { tree, report, from: r.head, title: r.title })
    }

    /// The last version of the copy that the original has: one of its own, or the last one merged.
    fn last_common(&mut self, head: Id, into: Uuid, taken: Option<&Taken>) -> Result<Id> {
        let mut last: Option<(chrono::DateTime<chrono::Utc>, Id)> = None;
        let (mut seen, mut stack) = (HashSet::new(), vec![head]);
        while let Some(id) = stack.pop() {
            if !seen.insert(id) {
                continue;
            }
            let v: Version = self.get_json(id, kind::VERSION)?;
            if v.investigation == into {
                last = last.max(Some((v.date, id)));
            } else {
                stack.extend(v.parents);
            }
        }
        match (last, taken) {
            (Some((date, id)), Some(t)) if date > t.at => Ok(id),
            (_, Some(t)) => Ok(t.version),
            (Some((_, id)), None) => Ok(id),
            (None, None) => Err(not_from_there()),
        }
    }
}

fn not_from_there() -> Error {
    Error::Invalid("cette copie ne vient pas de ce projet".into())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::crypto::{Credentials, KdfParams};
    use crate::vault::{CreateOptions, Device, NewItem, Pick, Trust};
    use std::path::Path;

    fn person(dir: &Path, name: &str, sealed: bool) -> Vault {
        let device = Device::memory();
        device.create_account(name).unwrap();
        let credentials = sealed.then(|| Credentials::password("pw"));
        let opts = CreateOptions { name: name.into(), credentials, kdf: KdfParams::insecure_fast(), author: name.into() };
        Vault::create_on(&dir.join(format!("{name}.hush")), opts, device).unwrap()
    }

    fn note(v: &mut Vault, inv: Uuid, title: &str) -> Uuid {
        let u = v.add_item(inv, NewItem::text(title, "x")).unwrap();
        v.save().unwrap();
        u
    }

    fn rename(v: &mut Vault, inv: Uuid, item: Uuid, title: &str) {
        v.update_item(inv, item, |i| i.title = title.into()).unwrap();
        v.save().unwrap();
    }

    fn titles(v: &mut Vault, inv: Uuid) -> Vec<String> {
        let mut t: Vec<String> = v.items(inv).unwrap().into_iter().map(|i| i.title).collect();
        t.sort();
        t
    }

    fn give(from: &mut Vault, to: &mut Vault, inv: Uuid, dir: &Path) -> Received {
        let p = dir.join("envoi.hush");
        let code = from.share(inv, &p, KdfParams::insecure_fast()).unwrap();
        to.receive(&p, &code).unwrap().remove(0)
    }

    #[test]
    fn someone_who_is_not_in_gets_a_project_of_their_own() {
        for (one, two) in [(true, true), (true, false), (false, true), (false, false)] {
            let dir = tempfile::tempdir().unwrap();
            let (mut a, mut b) = (person(dir.path(), "renard", one), person(dir.path(), "hibou", two));
            let inv = a.create_investigation("Loutres").unwrap();
            note(&mut a, inv, "n");
            a.add_file(inv, "f.txt", "text/plain", &b"contenu"[..], None).unwrap();
            let r = give(&mut a, &mut b, inv, dir.path());
            let copy = r.investigation;
            assert_ne!(copy, inv);
            assert_eq!((r.copy, r.outcome, r.added, r.role), (true, Outcome::New, 2, Some(Role::Owner)));
            // it is theirs: they do everything, alone in it, with a key that is not the one they have elsewhere
            b.set_investigation(copy, Some("À moi".into()), None, None, None).unwrap();
            note(&mut b, copy, "de hibou");
            let m = b.members_view(copy).unwrap();
            assert_eq!(m.members.iter().map(|m| m.name.as_str()).collect::<Vec<_>>(), ["hibou"]);
            assert_eq!(b.investigation(copy).unwrap().members.len(), 1);
            let f = b.items(copy).unwrap().into_iter().find(|i| i.file.is_some()).unwrap();
            let mut out = vec![];
            b.read_file(copy, f.uuid, &mut out).unwrap();
            assert_eq!(out, b"contenu");
            // the past came with its signatures
            let h = b.history(copy).unwrap();
            assert!(h.len() > a.history(inv).unwrap().len());
            assert!(h.iter().all(|v| v.trust == Trust::Verified) && h.iter().any(|v| v.author == "renard"));
            // going back before the copy keeps it theirs
            let old = h.iter().find(|v| v.author == "renard").unwrap().id;
            b.restore(copy, old).unwrap();
            let t = b.investigation(copy).unwrap();
            assert_eq!((t.uuid, t.members.len(), t.members[0].name.as_str()), (copy, 1, "hibou"));
            // and it lasts
            let path = b.path().to_path_buf();
            let device = b.device.clone();
            drop(b);
            let unlock = if two { super::super::Unlock::Credentials(Credentials::password("pw")) } else { super::super::Unlock::None };
            let mut b = Vault::open_on(&path, unlock, "x", device).unwrap();
            assert_eq!(b.my_role(copy).unwrap(), Some(Role::Owner));
            assert_eq!(b.history(copy).unwrap().len(), h.len() + 1);
        }
    }

    #[test]
    fn several_projects_go_in_one_file_and_one_may_be_picked() {
        let dir = tempfile::tempdir().unwrap();
        let (mut a, mut b) = (person(dir.path(), "renard", true), person(dir.path(), "hibou", true));
        let (x, y, z) = (a.create_investigation("Loutres").unwrap(), a.create_investigation("Lisbonne").unwrap(), a.create_investigation("Privé").unwrap());
        for i in [x, y, z] {
            note(&mut a, i, "n");
        }
        let p = dir.path().join("p.hush");
        let code = a.share_many(&[x, y], &p, KdfParams::insecure_fast()).unwrap();
        assert_eq!(crate::vault::info(&p).unwrap().purpose, "share");
        let offers = b.look_into(&p, &code).unwrap();
        assert_eq!(offers.iter().map(|o| (o.title.as_str(), o.member, o.known, o.items)).collect::<Vec<_>>(), [("Lisbonne", false, false, 1), ("Loutres", false, false, 1)]);
        assert!(b.investigations().is_empty(), "looking changes nothing");
        assert!(a.look_into(&p, &code).unwrap().iter().all(|o| o.member && o.known));
        let got = b.receive_picked(&p, &code, &[Pick { investigation: x, update: None }]).unwrap();
        assert_eq!((got.len(), got[0].title.as_str(), b.investigations().len()), (1, "Loutres", 1));
        assert!(a.share_many(&[], &p, KdfParams::insecure_fast()).is_err());
        let own = a.path().to_path_buf();
        assert!(a.share(x, &own, KdfParams::insecure_fast()).is_err());
        assert_eq!(b.look_into(&p, &code).unwrap()[1].copies.len(), 1);
    }

    #[test]
    fn a_newer_file_updates_the_copy_or_makes_another() {
        let dir = tempfile::tempdir().unwrap();
        let (mut a, mut b) = (person(dir.path(), "renard", true), person(dir.path(), "hibou", false));
        let inv = a.create_investigation("Loutres").unwrap();
        let (n, m) = (note(&mut a, inv, "n"), note(&mut a, inv, "m"));
        let copy = give(&mut a, &mut b, inv, dir.path()).investigation;
        rename(&mut b, copy, n, "n de hibou");
        note(&mut b, copy, "ajout de hibou");
        rename(&mut a, inv, m, "m de renard");
        note(&mut a, inv, "ajout de renard");
        let p = dir.path().join("p2.hush");
        let code = a.share(inv, &p, KdfParams::insecure_fast()).unwrap();
        let pick = [Pick { investigation: inv, update: Some(copy) }];
        let r = b.receive_picked(&p, &code, &pick).unwrap().remove(0);
        assert_eq!((r.investigation, r.copy, r.outcome, r.added, r.changed, r.conflicts), (copy, true, Outcome::Merged, 1, 1, 0));
        assert_eq!(titles(&mut b, copy), ["ajout de hibou", "ajout de renard", "m de renard", "n de hibou"]);
        assert_eq!(b.members_view(copy).unwrap().members.len(), 1, "the members of the original stay out");
        assert_eq!(b.investigation(copy).unwrap().members.len(), 1);
        assert_eq!(b.receive_picked(&p, &code, &pick).unwrap()[0].outcome, Outcome::UpToDate);
        assert!(b.receive(&p, &code).unwrap()[0].copy);
        assert_eq!(b.investigations().len(), 2);
        let other = b.create_investigation("Autre").unwrap();
        assert!(b.receive_picked(&p, &code, &[Pick { investigation: inv, update: Some(other) }]).is_err());
    }

    /// hibou has a copy, works in it, then is let into the original.
    fn both(dir: &Path, role: Role, sealed: bool) -> (Vault, Vault, Uuid, Uuid, [Uuid; 3]) {
        let (mut a, mut b) = (person(dir, "renard", true), person(dir, "hibou", sealed));
        let inv = a.create_investigation("Loutres").unwrap();
        let items = [note(&mut a, inv, "un"), note(&mut a, inv, "deux"), note(&mut a, inv, "trois")];
        let copy = give(&mut a, &mut b, inv, dir).investigation;
        let key = b.identity_for(inv).unwrap().key;
        a.admit_member(inv, &key, "hibou", role).unwrap();
        let r = give(&mut a, &mut b, inv, dir);
        assert_eq!((r.investigation, r.copy, r.role), (inv, false, Some(role)));
        (a, b, inv, copy, items)
    }

    #[test]
    fn a_copy_goes_back_into_the_original() {
        for sealed in [true, false] {
            let dir = tempfile::tempdir().unwrap();
            let (mut a, mut b, inv, copy, [un, deux, trois]) = both(dir.path(), Role::Writer, sealed);
            assert!(!b.copies().unwrap()[0].ahead, "nothing to merge yet");
            b.set_investigation(copy, Some("Ma version".into()), None, None, None).unwrap();
            rename(&mut b, copy, un, "un de hibou");
            rename(&mut b, copy, deux, "deux de hibou");
            b.delete_item(copy, trois).unwrap();
            let f = b.add_file(copy, "f.txt", "text/plain", &b"contenu"[..], None).unwrap();
            b.link(copy, un, f, "voir").unwrap();
            b.save().unwrap();
            rename(&mut b, inv, deux, "deux du groupe");

            let c = b.copies().unwrap().remove(0);
            assert_eq!((c.investigation, c.into, c.ahead), (copy, Some(inv), true));
            let before = b.history(inv).unwrap().len();
            let r = b.preview_merge(copy, inv).unwrap();
            assert_eq!((r.added, r.changed, r.removed, r.conflicts), (1, 1, 1, 1));
            assert_eq!(b.history(inv).unwrap().len(), before, "looking changes nothing");
            b.merge_copy(copy, inv).unwrap();
            let t = b.investigation(inv).unwrap();
            assert_eq!((t.title.as_str(), t.uuid, t.members.len(), t.links.len()), ("Loutres", inv, 2, 1));
            assert_eq!(b.history(inv).unwrap().len(), before + 1, "one version");
            assert_eq!(b.conflict_items(inv, deux).unwrap().1.title, "deux de hibou");
            b.resolve_conflict(inv, deux, true).unwrap();
            b.save().unwrap();
            assert!(!b.copies().unwrap()[0].ahead);
            assert_eq!(b.preview_merge(copy, inv).unwrap().outcome, Outcome::UpToDate);
            assert_eq!(b.history(copy).unwrap()[0].author, "hibou", "the copy stays");

            // the others take it as any other change
            let r = give(&mut b, &mut a, inv, dir.path());
            assert_eq!((r.outcome, r.copy), (Outcome::FastForward, false));
            assert_eq!(titles(&mut a, inv), ["deux de hibou", "f.txt", "un de hibou"]);
            let mut out = vec![];
            a.read_file(inv, f, &mut out).unwrap();
            assert_eq!(out, b"contenu");

            // merged once, what the group removed since does not come back with the next merge
            b.delete_item(inv, un).unwrap();
            note(&mut b, copy, "encore");
            let r = b.merge_copy(copy, inv).unwrap();
            assert_eq!((r.added, r.changed, r.removed, r.conflicts), (1, 0, 0, 0));
            assert_eq!(titles(&mut b, inv), ["deux de hibou", "encore", "f.txt"]);
        }
    }

    #[test]
    fn only_who_may_write_merges_and_only_what_comes_from_there() {
        let dir = tempfile::tempdir().unwrap();
        let (mut a, mut b, inv, copy, _) = both(dir.path(), Role::Reader, true);
        note(&mut b, copy, "x");
        assert_eq!(b.copies().unwrap()[0].into, None);
        assert!(matches!(b.merge_copy(copy, inv), Err(Error::Refused(_))));
        let other = b.create_investigation("Autre").unwrap();
        assert!(b.merge_copy(copy, other).is_err());
        assert!(b.merge_copy(other, copy).is_err());
        // the owner takes the copy of someone who may not write: it is a copy of theirs, then a merge
        let r = give(&mut b, &mut a, copy, dir.path());
        assert!(r.copy);
        assert_eq!(a.copies().unwrap()[0].into, Some(inv));
        assert_eq!(a.merge_copy(r.investigation, inv).unwrap().added, 1);
    }

    #[test]
    fn someone_put_out_gets_a_copy_and_not_the_original_back() {
        let dir = tempfile::tempdir().unwrap();
        let (mut a, mut b, inv, _, _) = both(dir.path(), Role::Writer, true);
        let old = dir.path().join("avant.hush");
        let code = a.share(inv, &old, KdfParams::insecure_fast()).unwrap();
        let key = b.key_for(inv).unwrap();
        a.exclude(inv, &key).unwrap();
        assert!(give(&mut a, &mut b, inv, dir.path()).copy);
        assert_eq!(b.my_role(inv).unwrap(), Some(Role::Writer), "nothing told this copy of it yet");
        let _ = (old, code);
    }

    #[test]
    fn a_copy_can_be_shared_joined_and_backed_up_like_any_project() {
        let dir = tempfile::tempdir().unwrap();
        let (_, mut b, inv, copy, _) = both(dir.path(), Role::Writer, true);
        note(&mut b, copy, "x");
        b.merge_copy(copy, inv).unwrap();
        // someone let into the copy checks its whole past, which began elsewhere
        let mut c = person(dir.path(), "loutre", true);
        let key = c.identity_for(copy).unwrap().key;
        b.admit_member(copy, &key, "loutre", Role::Writer).unwrap();
        let r = give(&mut b, &mut c, copy, dir.path());
        assert_eq!((r.investigation, r.copy, r.role), (copy, false, Some(Role::Writer)));
        note(&mut c, copy, "de loutre");
        assert_eq!(give(&mut c, &mut b, copy, dir.path()).outcome, Outcome::FastForward);
        // the backup remembers where the copy comes from and what was merged
        let p = dir.path().join("s.hush");
        b.back_up(&[], &p, "phrase", KdfParams::insecure_fast()).unwrap();
        assert_eq!(crate::vault::info(&p).unwrap().purpose, "backup");
        let mut d = person(dir.path(), "goupil", false);
        let got = d.receive(&p, "phrase").unwrap();
        assert!(got.len() == 2 && got.iter().all(|r| r.restored && !r.copy));
        assert_eq!(d.copies().unwrap()[0].into, Some(inv));
        assert_eq!(d.merge_copy(copy, inv).unwrap().added, 1);
    }

    #[test]
    fn a_forged_past_is_refused() {
        let dir = tempfile::tempdir().unwrap();
        let (mut a, mut b) = (person(dir.path(), "renard", true), person(dir.path(), "hibou", true));
        let inv = a.create_investigation("Loutres").unwrap();
        note(&mut a, inv, "n");
        let head = a.root.investigations[&inv].head;
        let mut v: Version = a.get_json(head, kind::VERSION).unwrap();
        v.author = "quelqu'un d'autre".into();
        let forged = a.put_json(Some(inv), kind::VERSION, &v).unwrap();
        a.root.investigations.get_mut(&inv).unwrap().head = forged;
        a.work.remove(&inv);
        let p = dir.path().join("p.hush");
        let code = a.share(inv, &p, KdfParams::insecure_fast()).unwrap();
        assert!(matches!(b.receive(&p, &code), Err(Error::Refused(_))));
        assert!(b.investigations().is_empty());
    }
}
