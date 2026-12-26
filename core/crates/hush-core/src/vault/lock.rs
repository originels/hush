//! Giving a password to a vault that has none.
//!
//! Everything in it is readable, so it is all written again, sealed, in a new file beside it. That file is read back
//! whole with the password before it takes the place of the first. No readable copy is left on purpose: the blocks the
//! old file had on the disk are the system's from then on, and copies made before (backups of the computer) stay as
//! they are.

use std::collections::HashMap;
use std::path::Path;

use base64::Engine;
use uuid::Uuid;

use super::share::{beside, quoted_ids};
use super::{Vault, B64};
use crate::crypto::{self, Codec, Credentials, KdfParams, Key};
use crate::error::{Error, Result};
use crate::header::Header;
use crate::id::Id;
use crate::model::*;
use crate::store::Store;

impl Vault {
    /// Encrypts a vault made without a password. It keeps its number, so the account keeps its places in it, and its
    /// projects keep their versions, their signatures and their members.
    pub fn encrypt(&mut self, new: &Credentials, kdf: KdfParams) -> Result<()> {
        if !self.is_plain() {
            return Err(Error::Invalid("ce coffre est déjà chiffré".into()));
        }
        if new.password.is_empty() {
            return Err(Error::Invalid("mot de passe vide".into()));
        }
        self.save()?;
        if self.me.is_some() {
            self.store_side()?;
        }
        let path = self.path().to_path_buf();
        let tmp = beside(&path)?;
        let sealed = self.seal_into(&tmp, new, kdf).and_then(|key| self.store.replace_with(&tmp).map(|()| key));
        if sealed.is_err() {
            let _ = std::fs::remove_file(&tmp);
        }
        let key = sealed?;
        let mut v = Vault::read(&path, self.author.clone(), |_| Ok(key))?;
        v.clock = self.clock;
        v.bring_account(self.device.clone())?;
        *self = v;
        Ok(())
    }

    /// Writes the whole vault, sealed, in a new file, and reads it back.
    fn seal_into(&mut self, to: &Path, new: &Credentials, kdf: KdfParams) -> Result<Key> {
        let salt = crypto::random_bytes::<32>();
        let mut header = Header::new_sealed(self.header.vault_id(), new.flags(), kdf, salt);
        let key = crypto::random_key();
        let kek = crypto::derive_kek(new, kdf, &salt)?;
        header.seal_password_slot(&kek, &key);
        let mut root = self.root.clone();
        root.investigations.clear();
        (root.keyring, root.parent) = (None, None);
        let mut v = Vault::assemble(Store::create(to, &header.bytes)?, header, Some(key.clone()), root.clone(), self.author.clone());
        v.root = self.carry(&mut v, None, &root)?;
        for (inv, r) in self.root.investigations.clone() {
            let ek = crypto::random_key();
            v.inv_codecs.insert(inv, Codec::sealed(&ek, "enquete"));
            v.keyring.insert(inv, vec![KeyEntry { epoch: 0, key: B64.encode(ek.as_ref()), extra: Default::default() }]);
            let r = self.carry(&mut v, Some(inv), &r)?;
            v.root.investigations.insert(inv, r);
        }
        (v.keyring_dirty, v.root_dirty) = (true, true);
        v.write_root()?;
        let (all, projects) = (v.table.len(), v.root.investigations.clone());
        drop(v);

        // as it will be opened one day, and every object of it
        let mut back = Vault::read(to, String::new(), |h| {
            let kek = crypto::derive_kek(new, h.kdf(), &h.salt())?;
            h.unwrap_with_kek(&kek).ok_or(Error::BadCredentials)
        })?;
        let lost = || Error::Corrupt("le fichier chiffré est incomplet".into());
        if back.table.len() != all || back.root.investigations.len() != self.root.investigations.len() {
            return Err(lost());
        }
        for id in back.table.keys().copied().collect::<Vec<_>>() {
            back.get(id)?;
        }
        for (inv, r) in projects {
            let (a, b) = (back.tree_at(inv, r.head)?, self.investigation(inv)?);
            if back.ancestors(r.head)?.len() != self.ancestors(self.root.investigations[&inv].head)?.len() || !a.items.keys().eq(b.items.keys()) || !a.trash.keys().eq(b.trash.keys()) {
                return Err(lost());
            }
        }
        Ok(key)
    }

    /// The same words about the vault or one of its projects, naming the objects by what they are called in `to`, where
    /// they are written on the way.
    fn carry<T: serde::Serialize + serde::de::DeserializeOwned>(&mut self, to: &mut Vault, scope: Option<Uuid>, what: &T) -> Result<T> {
        let mut json = serde_json::to_vec(what)?;
        let named: Vec<(usize, Id)> = quoted_ids(&json).into_iter().filter(|(_, id)| self.table.contains_key(id)).collect();
        let (mut versions, mut map) = (vec![], HashMap::new());
        for (_, id) in &named {
            match (scope, self.get(*id)?) {
                (Some(_), (kind::VERSION, _)) => versions.push(*id),
                // the decisions, the cards, an account of an older version
                (_, (k, data)) => {
                    map.insert(*id, to.put(scope, k, &data)?);
                }
            }
        }
        if let Some(inv) = scope {
            map.extend(to.import_versions(self, inv, inv, &versions)?);
        }
        for (at, id) in named {
            json[at..at + 64].copy_from_slice(map[&id].hex().as_bytes());
        }
        Ok(serde_json::from_slice(&json)?)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::vault::{CreateOptions, Device, LinkOptions, NewItem, Trust, Unlock};
    use crate::Role;

    const PW: &str = "sept girafes traversent un pont rouge";

    fn person(dir: &Path, name: &str) -> (Vault, Device) {
        let device = Device::memory();
        device.create_account(name).unwrap();
        let opts = CreateOptions { name: name.into(), credentials: None, kdf: KdfParams::insecure_fast(), author: name.into() };
        (Vault::create_on(&dir.join(format!("{name}.hush")), opts, device.clone()).unwrap(), device)
    }

    fn lock(v: &mut Vault) {
        v.encrypt(&Credentials::password(PW), KdfParams::insecure_fast()).unwrap();
    }

    fn note(v: &mut Vault, inv: Uuid, title: &str) -> Uuid {
        let u = v.add_item(inv, NewItem::text(title, "chouette lapone")).unwrap();
        v.save().unwrap();
        u
    }

    fn titles(v: &mut Vault, inv: Uuid) -> Vec<String> {
        let mut t: Vec<String> = v.items(inv).unwrap().into_iter().map(|i| i.title).collect();
        t.sort();
        t
    }

    fn give(from: &mut Vault, to: &mut Vault, inv: Uuid, dir: &Path) -> Uuid {
        let p = dir.join("envoi.hush");
        let code = from.share(inv, &p, KdfParams::insecure_fast()).unwrap();
        to.receive(&p, &code).unwrap().remove(0).investigation
    }

    fn names(dir: &Path) -> Vec<String> {
        let mut n: Vec<String> = std::fs::read_dir(dir).unwrap().map(|f| f.unwrap().file_name().into_string().unwrap()).collect();
        n.sort();
        n
    }

    #[test]
    fn a_vault_without_a_password_takes_one_and_keeps_everything() {
        let dir = tempfile::tempdir().unwrap();
        let (mut v, device) = person(dir.path(), "renard");
        device.set_photo(Some(&[0xFF, 0xD8, 0xFF, 1])).unwrap();
        v.reload_account().unwrap();
        let (inv, other) = (v.create_investigation("Loutres").unwrap(), v.create_investigation("Lisbonne").unwrap());
        let kept = note(&mut v, inv, "gardée");
        let gone = note(&mut v, inv, "jetée");
        v.tag(inv, "jalon", None).unwrap();
        v.update_item(inv, kept, |i| i.title = "renommée".into()).unwrap();
        v.delete_item(inv, gone).unwrap();
        let big: Vec<u8> = (0..3_000_000u32).flat_map(|n| (n.wrapping_mul(2_654_435_761)).to_le_bytes()).take(5 << 20).collect();
        let file = v.add_file(inv, "f.bin", "application/octet-stream", &big[..], None).unwrap();
        note(&mut v, other, "ailleurs");
        // a draft that nobody was sent
        v.set_manual(other, true).unwrap();
        note(&mut v, other, "brouillon");
        v.set_sync_enabled(true).unwrap();
        v.create_link(inv, LinkOptions::default()).unwrap();
        let before = (
            v.identity_for(inv).unwrap().key,
            v.persona_onion(inv),
            v.links(inv).len(),
            v.header.vault_id(),
            v.history(inv).unwrap().len(),
            v.investigation(inv).unwrap().trash.len(),
            (v.manual_status(other).unwrap().manual, v.manual_status(other).unwrap().drafts.added.len()),
        );
        let path = v.path().to_path_buf();
        assert_eq!(before.6, (true, 1));
        assert!(std::fs::read(&path).unwrap().windows(64).any(|w| w == &big[..64]), "it could be read");

        lock(&mut v);
        for again in [false, true] {
            if again {
                drop(v);
                assert!(matches!(Vault::open_on(&path, Unlock::None, "x", device.clone()), Err(Error::BadCredentials)));
                assert!(matches!(Vault::open_on(&path, Unlock::Credentials(Credentials::password("autre")), "x", device.clone()), Err(Error::BadCredentials)));
                v = Vault::open_on(&path, Unlock::Credentials(Credentials::password(PW)), "x", device.clone()).unwrap();
            }
            assert!(!v.is_plain());
            let after = (
                v.identity_for(inv).unwrap().key,
                v.persona_onion(inv),
                v.links(inv).len(),
                v.header.vault_id(),
                v.history(inv).unwrap().len(),
                v.investigation(inv).unwrap().trash.len(),
                (v.manual_status(other).unwrap().manual, v.manual_status(other).unwrap().drafts.added.len()),
            );
            assert_eq!(before, after);
            assert_eq!(titles(&mut v, inv), ["f.bin", "renommée"]);
            assert_eq!(titles(&mut v, other), ["ailleurs", "brouillon"]);
            assert!(v.history(inv).unwrap().iter().all(|v| v.trust == Trust::Verified));
            assert_eq!(v.my_role(inv).unwrap(), Some(Role::Owner));
            let first = v.root.investigations[&inv].tags["jalon"];
            assert_eq!(v.tree_at(inv, first).unwrap().items.len(), 2);
            let mut out = vec![];
            v.read_file(inv, file, &mut out).unwrap();
            assert!(out == big);
        }
        // nothing of it can be read any more, and no other file is left beside it
        let all = std::fs::read(&path).unwrap();
        for word in ["Loutres", "Lisbonne", "chouette", "renard", "renomm", "jalon"] {
            assert!(!all.windows(word.len()).any(|w| w == word.as_bytes()), "{word}");
        }
        assert!(!all.windows(64).any(|w| w == &big[..64]));
        assert_eq!(names(dir.path()), ["renard.hush"]);
        // and one goes on working in it, then changes that password
        note(&mut v, inv, "après");
        v.change_credentials(&Credentials::password("une autre phrase"), KdfParams::insecure_fast()).unwrap();
        drop(v);
        let mut v = Vault::open_on(&path, Unlock::Credentials(Credentials::password("une autre phrase")), "x", device).unwrap();
        assert_eq!(titles(&mut v, inv), ["après", "f.bin", "renommée"]);
        assert!(v.encrypt(&Credentials::password(PW), KdfParams::insecure_fast()).is_err(), "it has one");
    }

    #[test]
    fn the_members_still_exchange_their_changes() {
        let dir = tempfile::tempdir().unwrap();
        let ((mut a, _), (mut b, _)) = (person(dir.path(), "renard"), person(dir.path(), "hibou"));
        let inv = a.create_investigation("Loutres").unwrap();
        note(&mut a, inv, "de renard");
        let key = b.identity_for(inv).unwrap().key;
        a.admit_member(inv, &key, "hibou", Role::Writer).unwrap();
        assert_eq!(give(&mut a, &mut b, inv, dir.path()), inv);
        // one is locked, then the other
        lock(&mut a);
        note(&mut a, inv, "de renard, après");
        note(&mut b, inv, "de hibou");
        give(&mut b, &mut a, inv, dir.path());
        give(&mut a, &mut b, inv, dir.path());
        lock(&mut b);
        note(&mut b, inv, "de hibou, après");
        give(&mut b, &mut a, inv, dir.path());
        let all = ["de hibou", "de hibou, après", "de renard", "de renard, après"];
        assert_eq!((titles(&mut a, inv), titles(&mut b, inv)), (all.map(String::from).to_vec(), all.map(String::from).to_vec()));
        assert!(a.history(inv).unwrap().iter().all(|v| v.trust == Trust::Verified));
        // the same state: nothing goes round in circles
        let h = a.history(inv).unwrap().len();
        give(&mut a, &mut b, inv, dir.path());
        give(&mut b, &mut a, inv, dir.path());
        assert_eq!(a.history(inv).unwrap().len(), h);
    }

    #[test]
    fn a_copy_of_a_project_still_knows_where_it_comes_from() {
        let dir = tempfile::tempdir().unwrap();
        let ((mut a, _), (mut b, _)) = (person(dir.path(), "renard"), person(dir.path(), "hibou"));
        let inv = a.create_investigation("Loutres").unwrap();
        note(&mut a, inv, "un");
        let copy = give(&mut a, &mut b, inv, dir.path());
        note(&mut b, copy, "deux");
        let back = give(&mut b, &mut a, copy, dir.path());
        a.merge_copy(back, inv).unwrap();
        lock(&mut a);
        assert_eq!(titles(&mut a, inv), ["deux", "un"]);
        let of = a.copies().unwrap().remove(0);
        assert_eq!((of.investigation, of.into, of.ahead), (back, Some(inv), false));
        note(&mut a, back, "trois");
        a.merge_copy(back, inv).unwrap();
        assert_eq!(titles(&mut a, inv), ["deux", "trois", "un"]);
    }

    #[test]
    fn a_damaged_vault_is_left_as_it_is() {
        let dir = tempfile::tempdir().unwrap();
        let (mut v, _) = person(dir.path(), "renard");
        let inv = v.create_investigation("Loutres").unwrap();
        let first = note(&mut v, inv, "un");
        note(&mut v, inv, "deux");
        assert!(v.encrypt(&Credentials::password(""), KdfParams::insecure_fast()).is_err());
        let id = v.investigation(inv).unwrap().items[&first];
        let at = v.table[&id].at;
        v.store.wipe(at).unwrap();
        let path = v.path().to_path_buf();
        let before = std::fs::read(&path).unwrap();
        assert!(v.encrypt(&Credentials::password(PW), KdfParams::insecure_fast()).is_err());
        assert!(v.is_plain());
        assert_eq!(names(dir.path()), ["renard.hush"]);
        assert!(std::fs::read(&path).unwrap() == before);
        note(&mut v, inv, "trois");
    }
}
