//! Backing up projects for oneself, and taking one's place back in them on another device.
//!
//! A backup is an ordinary `.hush` file, always encrypted, locked by a password its owner chose. It
//! holds whole projects, drafts included, and for each one the key its owner signs with there: the
//! place. A share (share.rs) never holds one. The profile stays out: whoever takes the place back
//! goes by the name of the device they are on.
//!
//! A place is only ever taken from a file someone opened by hand. Sync ignores them.

use std::collections::BTreeMap;
use std::path::Path;

use base64::Engine;
use uuid::Uuid;

use super::share::beside;
use super::sign::{key_of_seed, persona_of};
use super::{CreateOptions, Unlock, Vault, B64};
use crate::crypto::{Credentials, KdfParams};
use crate::error::{Error, Result};
use crate::header::flags;
use crate::model::KeptPlace;

impl Vault {
    /// Whether this file is a backup, rather than a vault to work in.
    pub fn is_backup(&self) -> bool {
        !self.root.places.is_empty()
    }

    /// Writes these projects (none given: all of them) into a new file that `password` opens. The
    /// file is read back before it takes the place of what was at `dest`.
    pub fn back_up(&mut self, only: &[Uuid], dest: &Path, password: &str, kdf: KdfParams) -> Result<usize> {
        if password.is_empty() {
            return Err(Error::Invalid("une sauvegarde a besoin d'un mot de passe".into()));
        }
        self.not_this_file(dest)?;
        self.ensure_identity()?;
        self.save()?;
        let invs: Vec<Uuid> = if only.is_empty() { self.root.investigations.keys().copied().collect() } else { only.to_vec() };
        if invs.is_empty() {
            return Err(Error::Invalid("il n'y a aucun projet à sauvegarder".into()));
        }
        let tmp = beside(dest)?;
        let result = self.write_backup(&invs, &tmp, password, kdf, flags::BACKUP).and_then(|()| Ok(std::fs::rename(&tmp, dest)?));
        if result.is_err() {
            let _ = std::fs::remove_file(&tmp);
        }
        result.map(|()| invs.len())
    }

    fn write_backup(&mut self, invs: &[Uuid], path: &Path, password: &str, kdf: KdfParams, purpose: u16) -> Result<()> {
        let credentials = || Credentials::password(password);
        let name = format!("Sauvegarde · {}", self.root.name);
        let opts = CreateOptions { name, credentials: Some(credentials()), kdf, author: self.author.clone() };
        let mut pkg = Vault::create_inner(path, opts, None, purpose)?;
        let mut places = BTreeMap::new();
        for inv in invs {
            let r = self.root.investigations.get(inv).cloned().ok_or_else(|| Error::NotFound("projet".into()))?;
            self.pack(&mut pkg, *inv, r, true)?;
            let (_, key) = self.signing_for(*inv)?;
            let onion = self.persona(*inv).map(|p| p.onion_secret.clone());
            places.insert(*inv, KeptPlace { secret: B64.encode(key.to_bytes()), onion_secret: onion, extra: Default::default() });
        }
        pkg.root.places = places;
        pkg.root_dirty = true;
        pkg.write_root()?;
        drop(pkg);
        // a backup that does not open is worse than none: read it back, as it will be one day
        let mut back = Vault::open(path, Unlock::Credentials(credentials()), self.author.clone())?;
        for inv in invs {
            let head = |v: &Vault| v.root.investigations.get(inv).map(|r| r.head);
            let (theirs, ours) = (head(&back), head(self));
            let (Some(theirs), Some(ours)) = (theirs, ours) else { return Err(Error::Corrupt("sauvegarde incomplète".into())) };
            let (a, b) = (back.tree_at(*inv, theirs)?, self.tree_at(*inv, ours)?);
            if a.items.len() != b.items.len() || !back.root.places.contains_key(inv) {
                return Err(Error::Corrupt("sauvegarde incomplète".into()));
            }
            for i in a.items.values().chain(a.trash.values()) {
                let item: crate::model::Item = back.get_json(*i, crate::model::kind::ITEM)?;
                if let Some(f) = item.file {
                    back.read_file(*inv, item.uuid, &mut std::io::sink()).or_else(|e| match e {
                        // in the trash, it is not read by its number
                        Error::NotFound(_) => back.get(f.id).map(|_| 0),
                        e => Err(e),
                    })?;
                }
            }
        }
        Ok(())
    }

    /// Signs from now on with the key of a backup, in a project where this device has no place of its
    /// own. Says whether the place is (or was already) this device's.
    pub(super) fn take_place(&mut self, inv: Uuid, kept: &KeptPlace) -> Result<bool> {
        self.ensure_identity()?;
        let key = key_of_seed(&kept.secret)?;
        let mine = self.key_for(inv);
        if mine.as_ref() == Some(&key) {
            return Ok(true);
        }
        let g = self.governance(inv)?;
        // someone who is already in stays who they are, and someone who was excluded does not come back
        let taken = if g.open { self.persona(inv).is_some() } else { mine.is_some_and(|k| g.role(&k).is_some()) };
        if taken || !(g.open || g.role(&key).is_some()) {
            return Ok(false);
        }
        let me = self.me.as_mut().unwrap();
        let p = persona_of(&me.account, inv, kept);
        me.personas.retain(|p| p.investigation != Some(inv));
        me.personas.push(p);
        self.store_side()?;
        self.govs.remove(&inv);
        self.work.remove(&inv);
        Ok(true)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::crypto;
    use crate::vault::{Device, NewItem, Outcome, Trust};
    use crate::Role;
    use std::path::PathBuf;

    const PW: &str = "phrase de la sauvegarde";

    struct Mac {
        device: Device,
        vault: Vault,
    }

    fn mac(dir: &Path, name: &str) -> Mac {
        let device = Device::memory();
        device.create_account(name).unwrap();
        let opts = CreateOptions { name: name.into(), credentials: Some(Credentials::password("pw")), kdf: KdfParams::insecure_fast(), author: name.into() };
        let vault = Vault::create_on(&dir.join(format!("{name}.hush")), opts, device.clone()).unwrap();
        Mac { device, vault }
    }

    fn save(v: &mut Vault, only: &[Uuid], to: &Path) -> PathBuf {
        v.back_up(only, to, PW, KdfParams::insecure_fast()).unwrap();
        to.to_path_buf()
    }

    fn note(v: &mut Vault, inv: Uuid, title: &str) -> Result<()> {
        v.add_item(inv, NewItem::text(title, "x"))?;
        v.save()
    }

    fn give(from: &mut Vault, to: &mut Vault, inv: Uuid, file: &Path) {
        let code = from.share(inv, file, KdfParams::insecure_fast()).unwrap();
        to.receive(file, &code).unwrap();
    }

    fn my_name(v: &mut Vault, inv: Uuid) -> String {
        v.members_view(inv).unwrap().members.into_iter().find(|m| m.me).unwrap().name
    }

    #[test]
    fn a_backup_brings_my_place_back_under_the_profile_of_the_new_device() {
        let dir = tempfile::tempdir().unwrap();
        let mut a = mac(dir.path(), "renard");
        let inv = a.vault.create_investigation("Piste").unwrap();
        note(&mut a.vault, inv, "avant").unwrap();
        a.vault.add_file(inv, "f.txt", "text/plain", &b"contenu"[..], None).unwrap();
        a.vault.save().unwrap();
        let key = a.vault.key_for(inv).unwrap();
        let before = a.vault.history(inv).unwrap().len();
        let file = save(&mut a.vault, &[inv], &dir.path().join("s.hush"));
        assert!(!a.vault.is_backup());

        let mut b = mac(dir.path(), "goupil");
        assert!(matches!(b.vault.receive(&file, "autre"), Err(Error::BadCredentials)));
        let got = b.vault.receive(&file, PW).unwrap();
        assert_eq!((got.len(), got[0].outcome, got[0].restored), (1, Outcome::New, true));
        assert_eq!((got[0].backup, got[0].role), (true, Some(Role::Owner)));
        assert_eq!((b.vault.my_role(inv).unwrap(), b.vault.key_for(inv).unwrap()), (Some(Role::Owner), key.clone()));
        // the profile is the device's: seen at once, nothing of the old one came
        assert_eq!((my_name(&mut b.vault, inv).as_str(), b.vault.identity().unwrap().name.as_str()), ("goupil", "goupil"));
        assert_eq!(b.vault.members_view(inv).unwrap().members.len(), 1, "the same person, not a second one");
        note(&mut b.vault, inv, "après").unwrap();
        let h = b.vault.history(inv).unwrap();
        assert!(h.len() > before);
        for v in h {
            assert_eq!(b.vault.verify(v.id).unwrap(), Trust::Verified);
        }

        // it lasts, and the vault worked in is not a backup
        let path = b.vault.path().to_path_buf();
        drop(b.vault);
        let mut v = Vault::open_on(&path, Unlock::Credentials(Credentials::password("pw")), "x", b.device.clone()).unwrap();
        assert_eq!((v.my_role(inv).unwrap(), v.key_for(inv).unwrap(), v.is_backup()), (Some(Role::Owner), key, false));
        // the old Mac takes the work done since: still one person
        give(&mut v, &mut a.vault, inv, &dir.path().join("retour.hush"));
        assert_eq!(a.vault.members_view(inv).unwrap().members.len(), 1);
        assert_eq!(a.vault.items(inv).unwrap().len(), 3);
    }

    /// The first backups did not say in their header what they were.
    #[test]
    fn a_backup_from_before_the_mark_opens_too() {
        let dir = tempfile::tempdir().unwrap();
        let (mut a, mut b) = (mac(dir.path(), "renard"), mac(dir.path(), "goupil"));
        let inv = a.vault.create_investigation("Piste").unwrap();
        note(&mut a.vault, inv, "n").unwrap();
        let p = dir.path().join("s.hush");
        a.vault.write_backup(&[inv], &p, PW, KdfParams::insecure_fast(), 0).unwrap();
        assert_eq!(crate::vault::info(&p).unwrap().purpose, "vault");
        assert!(b.vault.look_into(&p, PW).unwrap()[0].member);
        assert!(b.vault.receive(&p, PW).unwrap()[0].restored);
        assert_eq!(b.vault.my_role(inv).unwrap(), Some(Role::Owner));
    }

    #[test]
    fn a_share_never_holds_a_place() {
        let dir = tempfile::tempdir().unwrap();
        let (mut a, mut b) = (mac(dir.path(), "renard"), mac(dir.path(), "hibou"));
        let inv = a.vault.create_investigation("Piste").unwrap();
        note(&mut a.vault, inv, "n").unwrap();
        let p = dir.path().join("p.hush");
        let code = a.vault.share(inv, &p, KdfParams::insecure_fast()).unwrap();
        assert!(!Vault::open(&p, Unlock::Credentials(Credentials::password(&code)), "x").unwrap().is_backup());
        let got = b.vault.receive(&p, &code).unwrap();
        assert_eq!((got[0].backup, got[0].restored, got[0].role), (false, false, Some(Role::Owner)));
        assert!(got[0].copy && got[0].investigation != inv && b.vault.my_role(inv).is_err(), "a project of one's own, not renard's");
        // a place found again later, beside that copy
        let file = save(&mut a.vault, &[], &dir.path().join("s.hush"));
        let got = b.vault.receive(&file, PW).unwrap();
        assert_eq!((got[0].restored, b.vault.my_role(inv).unwrap()), (true, Some(Role::Owner)));
        note(&mut b.vault, inv, "de retour").unwrap();
    }

    #[test]
    fn someone_who_is_in_stays_who_they_are() {
        let dir = tempfile::tempdir().unwrap();
        let (mut a, mut b) = (mac(dir.path(), "renard"), mac(dir.path(), "hibou"));
        let inv = a.vault.create_investigation("Piste").unwrap();
        let hibou = b.vault.identity_for(inv).unwrap().key;
        a.vault.admit_member(inv, &hibou, "hibou", Role::Writer).unwrap();
        note(&mut a.vault, inv, "n").unwrap();
        let mine = save(&mut a.vault, &[inv], &dir.path().join("renard-s.hush"));
        give(&mut a.vault, &mut b.vault, inv, &dir.path().join("p.hush"));
        // renard's backup does not turn hibou into renard
        let got = b.vault.receive(&mine, PW).unwrap();
        assert_eq!((got[0].restored, b.vault.key_for(inv).unwrap(), b.vault.my_role(inv).unwrap()), (false, hibou.clone(), Some(Role::Writer)));

        // hibou's own backup gives a writer, no more; and nothing where hibou was excluded since
        let theirs = save(&mut b.vault, &[inv], &dir.path().join("hibou-s.hush"));
        let mut c = mac(dir.path(), "chouette");
        assert!(c.vault.receive(&theirs, PW).unwrap()[0].restored);
        assert_eq!(c.vault.my_role(inv).unwrap(), Some(Role::Writer));
        assert!(c.vault.admit_member(inv, &"ab".repeat(32), "x", Role::Reader).is_err());
        a.vault.exclude(inv, &hibou).unwrap();
        let mut d = mac(dir.path(), "effraie");
        // this vault already knows of the exclusion
        let p2 = dir.path().join("p2.hush");
        let code = a.vault.share(inv, &p2, KdfParams::insecure_fast()).unwrap();
        d.vault.receive_only(&p2, &code, Some(inv), true).unwrap();
        let got = d.vault.receive(&theirs, PW).unwrap();
        assert!(!got[0].restored && got[0].copy);
        assert_eq!(d.vault.my_role(inv).unwrap(), None);
    }

    #[test]
    fn sync_never_takes_a_place() {
        let dir = tempfile::tempdir().unwrap();
        let (mut a, mut b) = (mac(dir.path(), "renard"), mac(dir.path(), "hibou"));
        let inv = a.vault.create_investigation("Piste").unwrap();
        note(&mut a.vault, inv, "n").unwrap();
        let file = save(&mut a.vault, &[inv], &dir.path().join("s.hush"));
        let got = b.vault.receive_only(&file, PW, Some(inv), true).unwrap();
        assert_eq!((got[0].restored, b.vault.my_role(inv).unwrap()), (false, None));
    }

    /// Vaults made before accounts were apart sign with a key of their own.
    #[test]
    fn projects_signed_with_an_old_key_come_back_too() {
        let dir = tempfile::tempdir().unwrap();
        let mut a = mac(dir.path(), "renard");
        a.vault.ensure_identity().unwrap();
        let old = ed25519_dalek::SigningKey::from_bytes(&crypto::random_bytes::<32>());
        a.vault.me.as_mut().unwrap().old = Some(old.clone());
        a.vault.store_side().unwrap();
        let inv = a.vault.create_investigation("Ancienne").unwrap();
        note(&mut a.vault, inv, "n").unwrap();
        let (key, role) = (a.vault.key_for(inv).unwrap(), a.vault.my_role(inv).unwrap());
        assert_eq!(role, Some(Role::Owner));
        let file = save(&mut a.vault, &[], &dir.path().join("s.hush"));
        assert_eq!(a.vault.key_for(inv).unwrap(), key, "backing up changes nothing in the vault");
        let mut b = mac(dir.path(), "goupil");
        assert!(b.vault.receive(&file, PW).unwrap()[0].restored);
        assert_eq!((b.vault.key_for(inv).unwrap(), b.vault.my_role(inv).unwrap()), (key, Some(Role::Owner)));
        note(&mut b.vault, inv, "après").unwrap();
    }

    #[test]
    fn everything_comes_back_drafts_included() {
        let dir = tempfile::tempdir().unwrap();
        let mut a = mac(dir.path(), "renard");
        let (one, two) = (a.vault.create_investigation("un").unwrap(), a.vault.create_investigation("deux").unwrap());
        note(&mut a.vault, two, "envoyé").unwrap();
        a.vault.set_manual(two, true).unwrap();
        note(&mut a.vault, two, "brouillon").unwrap();
        let file = save(&mut a.vault, &[], &dir.path().join("s.hush"));
        let mut b = mac(dir.path(), "goupil");
        assert_eq!(b.vault.receive(&file, PW).unwrap().len(), 2);
        assert_eq!(b.vault.my_role(one).unwrap(), Some(Role::Owner));
        let s = b.vault.manual_status(two).unwrap();
        assert!(s.manual && s.drafts.added.len() == 1, "the draft is still one: it was not sent");
        assert_eq!(b.vault.items(two).unwrap().len(), 2);

        // over a project already here: what is missing comes, and drafts stay drafts
        note(&mut a.vault, two, "encore").unwrap();
        save(&mut a.vault, &[two], &file);
        b.vault.receive(&file, PW).unwrap();
        assert_eq!(b.vault.items(two).unwrap().len(), 3);
        assert_eq!(b.vault.manual_status(two).unwrap().drafts.added.len(), 2);
        assert_eq!(b.vault.receive(&file, PW).unwrap()[0].outcome, Outcome::UpToDate);
    }

    #[test]
    fn a_failed_backup_leaves_the_last_one_alone() {
        let dir = tempfile::tempdir().unwrap();
        let mut a = mac(dir.path(), "renard");
        let file = dir.path().join("s.hush");
        assert!(a.vault.back_up(&[], &file, PW, KdfParams::insecure_fast()).is_err(), "nothing to back up");
        let inv = a.vault.create_investigation("Piste").unwrap();
        save(&mut a.vault, &[inv], &file);
        let good = std::fs::read(&file).unwrap();
        assert!(a.vault.back_up(&[inv, Uuid::new_v4()], &file, PW, KdfParams::insecure_fast()).is_err());
        assert!(a.vault.back_up(&[inv], &file, "", KdfParams::insecure_fast()).is_err());
        let own = a.vault.path().to_path_buf();
        assert!(a.vault.back_up(&[inv], &own, PW, KdfParams::insecure_fast()).is_err());
        assert_eq!(std::fs::read(&file).unwrap(), good);
        let left: Vec<_> = std::fs::read_dir(dir.path()).unwrap().flatten().filter(|f| f.path().extension().is_some_and(|e| e == "tmp")).collect();
        assert!(left.is_empty());
    }
}
