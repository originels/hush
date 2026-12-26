//! The account: who one is, in every vault. It lives on the device, never in a `.hush` file, which
//! holds investigations and nothing about the account (docs/SYNC.md §1 bis).
//!
//! Every key is computed from one secret of 160 bits. Written out, that secret is the recovery key:
//! typed on another device, it computes the same keys again, without a file or a server. What
//! cannot be computed (keys of older versions, the photo, invitation links) goes in a backup file
//! that only the recovery key opens.

use std::collections::{BTreeMap, HashMap};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, OnceLock};

use base64::Engine;
use chrono::{DateTime, Utc};
use ed25519_dalek::SigningKey;
use serde::{Deserialize, Serialize};
use zeroize::Zeroizing;

use super::sign::{checked_name, decode_seed, IdentityInfo, Me};
use super::{Vault, B64};
use crate::crypto::{self, Key};
use crate::error::{Error, Result};
use crate::id::{hex, Id};
use crate::model::*;

/// The account, in 160 random bits: every key it has is computed from them.
#[derive(Clone)]
pub struct AccountKey(Zeroizing<[u8; 20]>);

const PREFIX: &str = "HUSHKEY";
/// Crockford's alphabet: no I, L, O or U, which are read as something else.
const ALPHABET: &[u8; 32] = b"0123456789ABCDEFGHJKMNPQRSTVWXYZ";

impl AccountKey {
    fn random() -> Self {
        Self(Zeroizing::new(crypto::random_bytes()))
    }

    /// Names the account on the device, without telling the key.
    pub(super) fn id(&self) -> String {
        hex(&self.derive("hush v1 compte id")[..8])
    }

    /// A key for one use, computed from the account's: the same one on every device. Knowing it
    /// tells nothing about the account's key, nor about the others.
    pub(super) fn derive(&self, label: &str) -> Key {
        crypto::subkey(&crypto::sha256(self.0.as_ref()), label)
    }

    /// `HUSHKEY-` then 9 groups of 4 characters, the last one a check.
    pub fn to_text(&self) -> String {
        let mut bytes = self.0.to_vec();
        bytes.extend_from_slice(&crypto::sha256(self.0.as_ref())[..3]);
        let mut chars = String::new();
        for i in 0..36 {
            let bit = i * 5;
            let two = (u16::from(bytes[bit / 8]) << 8) | u16::from(*bytes.get(bit / 8 + 1).unwrap_or(&0));
            chars.push(ALPHABET[(two >> (11 - bit % 8) & 31) as usize] as char);
        }
        let groups: Vec<&str> = (0..9).map(|g| &chars[g * 4..g * 4 + 4]).collect();
        format!("{PREFIX}-{}", groups.join("-"))
    }

    /// Reads a key typed by hand: case, spaces and dashes do not matter.
    pub fn parse(text: &str) -> Result<Self> {
        let bad = || Error::Invalid("clé de récupération illisible : vérifie que tu l'as recopiée en entier".into());
        let clean: String = text.to_uppercase().chars().filter(|c| c.is_alphanumeric()).collect();
        let body = clean.strip_prefix(PREFIX).unwrap_or(&clean);
        let mut bits = 0u32;
        let mut n = 0;
        let mut bytes = Zeroizing::new(Vec::with_capacity(23));
        for c in body.chars() {
            let c = match c {
                'O' => '0',
                'I' | 'L' => '1',
                c => c,
            };
            let v = ALPHABET.iter().position(|a| *a as char == c).ok_or_else(bad)? as u32;
            bits = (bits << 5 | v) & 0xFFFF;
            n += 5;
            if n >= 8 {
                n -= 8;
                bytes.push((bits >> n) as u8);
            }
        }
        if body.chars().count() != 36 {
            return Err(bad());
        }
        let key = Self(Zeroizing::new(bytes[..20].try_into().map_err(|_| bad())?));
        if key.to_text().replace('-', "")[PREFIX.len()..].chars().skip(32).ne(body.chars().skip(32).map(|c| match c {
            'O' => '0',
            'I' | 'L' => '1',
            c => c,
        })) {
            return Err(bad());
        }
        Ok(key)
    }
}

/// The account, as this device keeps it.
#[derive(Clone, Serialize, Deserialize)]
struct Account {
    /// The recovery key.
    key: String,
    name: String,
    /// A small picture (base64), shown to the members of one's investigations (card.rs).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    photo: Option<String>,
    /// The picture stays on this device: the same one everywhere tells members of two
    /// investigations that they deal with the same person.
    #[serde(default)]
    photo_private: bool,
    /// The last change of the name or the picture. None: never, since cards exist.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    profile_at: Option<DateTime<Utc>>,
    created: DateTime<Utc>,
    /// The recovery key was written down.
    #[serde(default)]
    key_noted: bool,
    /// Everything the key cannot compute is in a backup file.
    #[serde(default)]
    saved: bool,
    /// Brought back with the key alone: the name is asked to the first investigation that knows it.
    #[serde(default)]
    guessed_name: bool,
    #[serde(flatten)]
    extra: Extra,
}

/// What the account has in one vault: nothing of it is in the vault's file.
#[derive(Clone, Default, Serialize, Deserialize)]
pub(super) struct Side {
    /// The vault's own key, in vaults made before accounts were apart.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub secret: Option<String>,
    #[serde(default)]
    pub personas: Vec<Persona>,
    /// None until sync was turned on or off.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub sync: Option<SyncState>,
    #[serde(flatten)]
    pub extra: Extra,
}

impl Side {
    /// Holds keys that the recovery key does not compute.
    fn imported(&self) -> bool {
        self.secret.is_some() || self.personas.iter().any(|p| !p.derived)
    }
}

/// A backup, before it is sealed with the recovery key.
#[derive(Serialize, Deserialize)]
struct Backup {
    account: Account,
    vaults: BTreeMap<String, Side>,
}

const BACKUP_MAGIC: &[u8] = b"HUSH-COMPTE-1\n";
const MAX_BACKUP: u64 = 64 << 20;
/// The biggest profile picture kept, in bytes.
const MAX_PHOTO: usize = 256 << 10;

/// The account as shown to people.
#[derive(Debug, Clone, Serialize)]
pub struct AccountInfo {
    #[serde(flatten)]
    pub identity: IdentityInfo,
    /// The recovery key was shown, and said to be kept.
    pub key_noted: bool,
    /// Some keys come from older versions: the recovery key alone does not bring them back.
    pub needs_backup: bool,
    /// They are in a backup file.
    pub saved: bool,
    /// The members of one's investigations see the picture.
    pub photo_shared: bool,
}

/// What the members see of the account.
pub(super) struct Profile {
    pub at: DateTime<Utc>,
    pub photo: Option<String>,
}

/// Where this device keeps the account, away from the vaults.
#[derive(Clone)]
pub enum Device {
    /// Lasts as long as the program.
    Memory(Arc<Mutex<BTreeMap<String, String>>>),
    Folder(PathBuf),
    /// A device in memory for each vault, so that one program can play several people (tests).
    PerVault,
}

impl Default for Device {
    fn default() -> Self {
        Device::PerVault
    }
}

const CURRENT: &str = "actuel";

impl Device {
    /// A device of its own, that forgets everything at the end.
    pub fn memory() -> Self {
        Device::Memory(Arc::default())
    }

    /// The user's folder for Hush (`HUSH_HOME` to choose another).
    pub fn standard() -> Result<Self> {
        let var = |k: &str| std::env::var_os(k).filter(|v| !v.is_empty()).map(PathBuf::from);
        let base = var("HUSH_HOME").or_else(|| {
            if cfg!(target_os = "macos") {
                var("HOME").map(|h| h.join("Library/Application Support/Hush"))
            } else if cfg!(windows) {
                var("APPDATA").map(|h| h.join("Hush"))
            } else {
                var("XDG_DATA_HOME").or_else(|| var("HOME").map(|h| h.join(".local/share"))).map(|h| h.join("hush"))
            }
        });
        let base = base.ok_or_else(|| Error::Invalid("dossier de l'utilisateur introuvable".into()))?;
        Ok(Device::Folder(base.join("comptes")))
    }

    pub(super) fn for_vault(self, id: &str) -> Self {
        static VAULTS: OnceLock<Mutex<HashMap<String, Device>>> = OnceLock::new();
        match self {
            Device::PerVault => VAULTS.get_or_init(Mutex::default).lock().unwrap().entry(id.into()).or_insert_with(Device::memory).clone(),
            d => d,
        }
    }

    /// None when there is no such file; a file that cannot be read is an error, never "no account".
    pub(super) fn read(&self, name: &str) -> Result<Option<Zeroizing<String>>> {
        match self {
            Device::Memory(m) => Ok(m.lock().unwrap().get(name).cloned().map(Zeroizing::new)),
            Device::Folder(d) => match std::fs::read_to_string(d.join(name)) {
                Ok(s) => Ok(Some(Zeroizing::new(s))),
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
                Err(e) => Err(e.into()),
            },
            Device::PerVault => Ok(None),
        }
    }

    pub(super) fn write(&self, name: &str, text: &str) -> Result<()> {
        match self {
            Device::Memory(m) => {
                m.lock().unwrap().insert(name.into(), text.into());
                Ok(())
            }
            Device::Folder(d) => write_private(&d.join(name), text.as_bytes()),
            Device::PerVault => Err(Error::Invalid("pas de compte sur cet appareil".into())),
        }
    }

    /// The vaults this account has something in.
    fn vaults(&self, account: &str) -> Result<Vec<String>> {
        let names: Vec<String> = match self {
            Device::Memory(m) => m.lock().unwrap().keys().filter_map(|k| k.strip_prefix(&format!("{account}/")).map(String::from)).collect(),
            Device::Folder(d) => match std::fs::read_dir(d.join(account)) {
                Ok(l) => l.filter_map(|f| f.ok()?.file_name().into_string().ok()).collect(),
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => vec![],
                Err(e) => return Err(e.into()),
            },
            Device::PerVault => vec![],
        };
        Ok(names.into_iter().filter_map(|n| n.strip_suffix(".json").map(String::from)).filter(|n| n != "compte").collect())
    }

    fn load(&self) -> Result<Option<(Account, AccountKey)>> {
        let Some(id) = self.read(CURRENT)? else { return Ok(None) };
        self.load_id(id.trim())
    }

    fn load_id(&self, id: &str) -> Result<Option<(Account, AccountKey)>> {
        let Some(text) = self.read(&format!("{}/compte.json", safe(id)?))? else { return Ok(None) };
        let a: Account = serde_json::from_str(&text)?;
        let key = AccountKey::parse(&a.key)?;
        Ok(Some((a, key)))
    }

    fn need(&self) -> Result<(Account, AccountKey)> {
        self.load()?.ok_or_else(|| Error::Invalid("pas de compte sur cet appareil".into()))
    }

    fn store(&self, a: &Account, key: &AccountKey) -> Result<()> {
        let id = key.id();
        self.write(&format!("{id}/compte.json"), &serde_json::to_string(a)?)?;
        if self.read(CURRENT)?.as_ref().map(|s| s.trim()) != Some(id.as_str()) {
            self.write(CURRENT, &id)?;
        }
        Ok(())
    }

    pub(super) fn side(&self, account: &AccountKey, vault: &str) -> Result<Option<Side>> {
        let text = self.read(&format!("{}/{}.json", account.id(), safe(vault)?))?;
        text.map(|t| serde_json::from_str(&t).map_err(Error::from)).transpose()
    }

    pub(super) fn store_side(&self, account: &AccountKey, vault: &str, side: &Side) -> Result<()> {
        self.write(&format!("{}/{}.json", account.id(), safe(vault)?), &Zeroizing::new(serde_json::to_string(side)?))
    }

    /// The key that sealed an account inside a file, in the version that did so.
    fn sealing_key(&self, id: &str) -> Option<AccountKey> {
        let text = self.read(&format!("{}.key", safe(id).ok()?)).ok()??;
        AccountKey::parse(&text).ok().filter(|k| k.id() == id)
    }

    // ── what the app and the terminal do with it ─────────────────────────────

    /// The account of this device, if there is one.
    pub fn account(&self) -> Result<Option<AccountInfo>> {
        let Some((a, key)) = self.load()? else { return Ok(None) };
        let mut needs_backup = false;
        for v in self.vaults(&key.id())? {
            needs_backup |= self.side(&key, &v)?.is_some_and(|s| s.imported());
        }
        Ok(Some(AccountInfo { identity: IdentityInfo::new(&a.name, &key.signing()), key_noted: a.key_noted, needs_backup, saved: a.saved, photo_shared: !a.photo_private }))
    }

    /// No account yet, but one is still inside a vault last opened by an older version: opening
    /// that vault brings it here.
    pub fn converting(&self) -> bool {
        let old_keys = match self {
            Device::Folder(d) => std::fs::read_dir(d).is_ok_and(|l| l.flatten().any(|f| f.path().extension().is_some_and(|e| e == "key"))),
            Device::Memory(m) => m.lock().unwrap().keys().any(|k| k.ends_with(".key")),
            Device::PerVault => false,
        };
        old_keys && matches!(self.read(CURRENT), Ok(None))
    }

    pub fn create_account(&self, name: &str) -> Result<()> {
        if self.load()?.is_some() {
            return Err(Error::Invalid("il y a déjà un compte sur cet appareil".into()));
        }
        self.new_account(checked_name(name)?).map(|_| ())
    }

    pub(super) fn new_account(&self, name: String) -> Result<()> {
        let key = AccountKey::random();
        self.store(&Account::new(&key, name), &key)
    }

    /// Computes the account again from its recovery key, with what a backup file adds. An account
    /// already here stays on the device: its own key brings it back.
    pub fn restore_account(&self, text: &str, backup: Option<&Path>, name: &str) -> Result<()> {
        let key = AccountKey::parse(text)?;
        // read before anything changes
        let backup = backup.map(|p| open_backup(p, &key)).transpose()?;
        let known = self.load_id(&key.id())?.map(|(a, _)| a);
        let mut a = match (known, &backup) {
            (Some(a), _) => a,
            (None, Some(b)) => b.account.clone(),
            (None, None) => Account { guessed_name: true, ..Account::new(&key, checked_name(name).unwrap_or_else(|_| "moi".into())) },
        };
        a.key = key.to_text();
        a.key_noted = true;
        if let Some(b) = backup {
            a.saved = true;
            a.photo = a.photo.or(b.account.photo);
            a.photo_private |= b.account.photo_private;
            a.profile_at = a.profile_at.max(b.account.profile_at);
            if a.guessed_name {
                a.name = b.account.name;
                a.guessed_name = false;
            }
            for (v, theirs) in b.vaults {
                let side = match self.side(&key, &v)? {
                    None => theirs,
                    Some(mut mine) => {
                        mine.secret = mine.secret.or(theirs.secret);
                        for p in theirs.personas {
                            // a key that was in use wins over one computed since for lack of it
                            match mine.personas.iter_mut().find(|m| m.investigation.is_some() && m.investigation == p.investigation) {
                                Some(m) if m.derived && !p.derived => *m = p,
                                Some(_) => {}
                                None => mine.personas.push(p),
                            }
                        }
                        mine.sync = mine.sync.or(theirs.sync);
                        mine
                    }
                };
                self.store_side(&key, &v, &side)?;
            }
        }
        self.store(&a, &key)
    }

    /// The recovery key.
    pub fn account_key(&self) -> Result<Zeroizing<String>> {
        Ok(Zeroizing::new(self.need()?.1.to_text()))
    }

    /// The recovery key is written down somewhere: no need to remind it.
    pub fn note_account_key(&self) -> Result<()> {
        self.change(|a| a.key_noted = true)
    }

    /// A new name; the keys stay, so earlier signatures stay yours.
    pub fn set_name(&self, name: &str) -> Result<()> {
        let name = checked_name(name)?;
        self.change(|a| {
            a.name = name;
            a.guessed_name = false;
            a.profile_at = Some(Utc::now());
        })
    }

    /// The name the investigations know, for an account brought back with its key alone: nothing changed.
    fn recall(&self, name: &str) -> Result<()> {
        let name = checked_name(name)?;
        self.change(|a| {
            a.name = name;
            a.guessed_name = false;
        })
    }

    /// None while the name is only a guess: the members know better.
    pub(super) fn profile(&self) -> Result<Option<Profile>> {
        Ok(self.load()?.filter(|(a, _)| !a.guessed_name).map(|(a, _)| Profile {
            at: a.profile_at.unwrap_or(DateTime::UNIX_EPOCH),
            photo: a.photo.filter(|_| !a.photo_private),
        }))
    }

    /// Whether the members of one's investigations see the picture.
    pub fn set_photo_shared(&self, on: bool) -> Result<()> {
        self.change(|a| {
            a.photo_private = !on;
            a.profile_at = Some(Utc::now());
        })
    }

    pub fn photo(&self) -> Result<Option<Vec<u8>>> {
        let Some(p) = self.load()?.and_then(|(a, _)| a.photo) else { return Ok(None) };
        B64.decode(p).map(Some).map_err(|_| Error::Corrupt("photo illisible".into()))
    }

    /// Sets the profile picture (None: removes it).
    pub fn set_photo(&self, photo: Option<&[u8]>) -> Result<()> {
        if photo.is_some_and(|p| p.len() > MAX_PHOTO) {
            return Err(Error::Invalid("photo trop lourde".into()));
        }
        self.change(|a| {
            a.photo = photo.filter(|p| !p.is_empty()).map(|p| B64.encode(p));
            a.profile_at = Some(Utc::now());
        })
    }

    fn change(&self, f: impl FnOnce(&mut Account)) -> Result<()> {
        let (mut a, key) = self.need()?;
        f(&mut a);
        self.store(&a, &key)
    }

    /// Writes everything the recovery key does not compute in a file that only this key opens.
    pub fn save_backup(&self, path: &Path) -> Result<()> {
        let (mut account, key) = self.need()?;
        account.saved = true;
        let mut vaults = BTreeMap::new();
        for v in self.vaults(&key.id())? {
            if let Some(s) = self.side(&key, &v)? {
                vaults.insert(v, s);
            }
        }
        let plain = Zeroizing::new(serde_json::to_vec(&Backup { account: account.clone(), vaults })?);
        let (nonce, ct) = crypto::seal(&key.derive(BACKUP_LABEL), BACKUP_MAGIC, &plain);
        write_private(path, &[BACKUP_MAGIC, &nonce, &ct].concat())?;
        self.store(&account, &key)
    }
}

const BACKUP_LABEL: &str = "hush v2 sauvegarde";

fn open_backup(path: &Path, key: &AccountKey) -> Result<Backup> {
    if std::fs::metadata(path)?.len() > MAX_BACKUP {
        return Err(Error::Invalid("ce fichier n'est pas une sauvegarde de compte Hush".into()));
    }
    let raw = std::fs::read(path)?;
    let body = raw
        .strip_prefix(BACKUP_MAGIC)
        .filter(|b| b.len() > 24)
        .ok_or_else(|| Error::Invalid("ce fichier n'est pas une sauvegarde de compte Hush".into()))?;
    let (nonce, ct) = body.split_at(24);
    let plain = crypto::open(&key.derive(BACKUP_LABEL), nonce.try_into().unwrap(), BACKUP_MAGIC, ct)
        .map(Zeroizing::new)
        .ok_or_else(|| Error::Invalid("cette clé n'ouvre pas cette sauvegarde".into()))?;
    Ok(serde_json::from_slice(&plain)?)
}

/// A name that comes from a file, as part of a path: only hexadecimal, so it leads nowhere else.
fn safe(id: &str) -> Result<&str> {
    if id.is_empty() || !id.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(Error::Corrupt("compte illisible".into()));
    }
    Ok(id)
}

/// Written whole or not at all, readable by the user only.
fn write_private(path: &Path, bytes: &[u8]) -> Result<()> {
    use std::io::Write;
    let dir = path.parent().ok_or_else(|| Error::Invalid("chemin".into()))?;
    if !dir.is_dir() {
        let mut d = std::fs::DirBuilder::new();
        #[cfg(unix)]
        std::os::unix::fs::DirBuilderExt::mode(&mut d, 0o700);
        d.recursive(true).create(dir)?;
    }
    let tmp = dir.join(format!(".{}.tmp", hex(&crypto::random_bytes::<8>())));
    let mut f = std::fs::OpenOptions::new();
    f.write(true).create_new(true);
    #[cfg(unix)]
    std::os::unix::fs::OpenOptionsExt::mode(&mut f, 0o600);
    let written = (|| {
        let mut out = f.open(&tmp)?;
        out.write_all(bytes)?;
        out.sync_all()?;
        std::fs::rename(&tmp, path)
    })();
    if written.is_err() {
        let _ = std::fs::remove_file(&tmp);
    }
    written?;
    if let Ok(d) = std::fs::File::open(dir) {
        let _ = d.sync_all();
    }
    Ok(())
}

impl Account {
    fn new(key: &AccountKey, name: String) -> Self {
        Self {
            key: key.to_text(),
            name,
            photo: None,
            photo_private: false,
            profile_at: None,
            created: Utc::now(),
            key_noted: false,
            saved: false,
            guessed_name: false,
            extra: Extra::new(),
        }
    }
}

impl AccountKey {
    /// Shows who the account is; it signs nothing in the investigations.
    fn signing(&self) -> SigningKey {
        SigningKey::from_bytes(&self.derive("hush v2 compte"))
    }
}

/// An account found inside a file, where older versions kept it.
struct Old {
    /// The key that sealed it, in the last version that did so.
    key: Option<AccountKey>,
    ident: Identity,
    sync: Option<SyncState>,
}

impl Vault {
    fn vault_name(&self) -> String {
        hex(&self.header.vault_id())
    }

    /// Reads this device's account and what it has in this vault. An account still inside the file
    /// moves to the device, then every copy of it is erased from the file.
    pub(super) fn load_account(&mut self) -> Result<()> {
        let mut current = self.device.load()?;
        let old = if self.root.accounts.is_empty() && self.root.identity.is_none() {
            None
        } else {
            self.old_account(current.as_ref().map(|(_, k)| k))
        };
        if current.is_none() {
            // the first vault opened since: its account becomes the device's, with the same key
            let Some(old) = &old else { return Ok(()) };
            let key = old.key.clone().unwrap_or_else(AccountKey::random);
            let a = Account {
                photo: old.ident.photo.clone(),
                key_noted: old.key.is_some() && old.ident.key_noted,
                ..Account::new(&key, old.ident.name.clone())
            };
            self.device.store(&a, &key)?;
            current = Some((a, key));
        }
        let (mut a, key) = current.unwrap();
        let mut side = self.device.side(&key, &self.vault_name())?;
        let mut mine = false;
        if let Some(old) = old {
            if let Some(s) = &side {
                // moved already, or someone else's: only what we hold may be erased
                mine = s.secret.as_ref() == Some(&old.ident.secret);
            } else {
                let s = Side { secret: Some(old.ident.secret), personas: old.ident.personas, sync: old.sync, extra: old.ident.extra };
                self.device.store_side(&key, &self.vault_name(), &s)?;
                side = Some(s);
                mine = true;
                a.saved = false;
                a.photo = a.photo.or(old.ident.photo);
                if a.guessed_name {
                    a.name = old.ident.name;
                    a.guessed_name = false;
                }
                self.device.store(&a, &key)?;
            }
        } else if side.as_ref().is_some_and(|s| s.secret.is_some()) {
            // stopped while erasing: what is left is ours, and unreadable
            mine = self.root.identity.is_some() || self.root.accounts.iter().any(|r| r.id == key.id() || self.device.sealing_key(&r.id).is_some());
        }
        self.enter_account(a, key, side.unwrap_or_default())?;
        if mine || (self.root.identity.is_none() && self.root.sync.is_some()) {
            self.erase_old_accounts()?;
        }
        self.recall_name()
    }

    /// Takes the account in after it changed on the device (name, photo, another account).
    pub fn reload_account(&mut self) -> Result<()> {
        self.save()?;
        self.me = None;
        self.sync = SyncState::default();
        self.sync_chosen = false;
        self.govs.clear();
        self.load_account()
    }

    fn enter_account(&mut self, a: Account, key: AccountKey, side: Side) -> Result<()> {
        let old = side.secret.as_deref().map(decode_seed).transpose()?.map(|s| SigningKey::from_bytes(&s));
        self.author = a.name.clone();
        self.me = Some(Me { name: a.name, signing: key.signing(), account: key, old, personas: side.personas, extra: side.extra });
        self.sync_chosen = side.sync.is_some();
        self.sync = side.sync.unwrap_or_default();
        Ok(())
    }

    /// Someone must be writing: the device's account, or a new one named after the author.
    pub(super) fn ensure_identity(&mut self) -> Result<()> {
        if self.me.is_some() {
            return Ok(());
        }
        if self.device.load()?.is_none() {
            self.device.new_account(self.author.clone())?;
        }
        let (a, key) = self.device.need()?;
        let side = self.device.side(&key, &self.vault_name())?.unwrap_or_default();
        self.enter_account(a, key, side)
    }

    /// Keeps what the account has in this vault, on the device.
    pub(super) fn store_side(&mut self) -> Result<()> {
        self.ensure_identity()?;
        let me = self.me.as_ref().unwrap();
        let side = Side {
            secret: me.old.as_ref().map(|k| B64.encode(k.to_bytes())),
            personas: me.personas.clone(),
            sync: self.sync_chosen.then(|| self.sync.clone()),
            extra: me.extra.clone(),
        };
        self.device.store_side(&me.account, &self.vault_name(), &side)
    }

    /// Brought back with the key alone, the account has no name: the investigations know it.
    fn recall_name(&mut self) -> Result<()> {
        if !self.device.need()?.0.guessed_name {
            return Ok(());
        }
        for inv in self.root.investigations.keys().copied().collect::<Vec<_>>() {
            let key = self.key_for(inv);
            // an investigation that cannot be read is no reason not to open the others
            let Ok(w) = self.load(inv) else { continue };
            let Some(name) = w.tree.members.iter().find(|m| Some(&m.key) == key.as_ref()).map(|m| m.name.clone()) else { continue };
            if self.device.recall(&name).is_ok() {
                self.me.as_mut().unwrap().name = name.clone();
                self.author = name;
                break;
            }
        }
        Ok(())
    }

    /// An account inside this file that this device may take: sealed with a key it has, or in the
    /// clear.
    fn old_account(&mut self, current: Option<&AccountKey>) -> Option<Old> {
        for r in self.root.accounts.clone().into_iter().rev() {
            let Some(key) = self.device.sealing_key(&r.id).or_else(|| current.filter(|k| k.id() == r.id).cloned()) else { continue };
            if let Ok(ident) = self.unseal::<Identity>(&key, "identite", r.identity) {
                let sync = r.sync.and_then(|id| self.unseal(&key, "synchro", id).ok());
                return Some(Old { key: Some(key), ident, sync });
            }
        }
        let ident = self.get_json::<Identity>(self.root.identity?, kind::IDENTITY).ok()?;
        let sync = self.root.sync.and_then(|id| self.get_json::<SyncState>(id, kind::SYNC).ok());
        Some(Old { key: None, ident, sync })
    }

    /// Overwrites every copy of our account the file still holds. Accounts sealed by others stay.
    fn erase_old_accounts(&mut self) -> Result<()> {
        let current = self.me.as_ref().map(|m| m.account.clone());
        let keys: Vec<AccountKey> = self
            .root
            .accounts
            .iter()
            .filter_map(|r| self.device.sealing_key(&r.id).or_else(|| current.clone().filter(|k| k.id() == r.id)))
            .collect();
        let ids: Vec<Id> = self.table.iter().filter(|(_, l)| l.scope.is_none()).map(|(id, _)| *id).collect();
        for id in ids {
            let ours = match self.get(id) {
                Ok((kind::IDENTITY | kind::SYNC, _)) => true,
                Ok((kind::ACCOUNT, data)) => {
                    keys.iter().any(|k| ["identite", "synchro"].iter().any(|part| self.unseal_bytes(k, part, &data).is_some()))
                }
                _ => false,
            };
            if ours {
                let at = self.table[&id].at;
                self.store.wipe(at)?;
                self.table.remove(&id);
            }
        }
        self.store.sync()?;
        self.root.accounts.retain(|r| !keys.iter().any(|k| k.id() == r.id));
        self.root.identity = None;
        self.root.sync = None;
        self.root_dirty = true;
        // a whole table, without what was erased
        self.since_full = super::FULL_EVERY;
        self.write_root()
    }

    fn unseal_bytes(&self, key: &AccountKey, part: &str, data: &[u8]) -> Option<Zeroizing<Vec<u8>>> {
        let (nonce, ct) = data.split_at_checked(24)?;
        let mut aad = format!("hush v1 compte {part} ").into_bytes();
        aad.extend_from_slice(&self.header.vault_id());
        crypto::open(&key.derive("hush v1 compte"), nonce.try_into().unwrap(), &aad, ct).map(Zeroizing::new)
    }

    fn unseal<T: serde::de::DeserializeOwned>(&mut self, key: &AccountKey, part: &str, id: Id) -> Result<T> {
        let (_, data) = self.get(id)?;
        let plain = self.unseal_bytes(key, part, &data).ok_or_else(|| Error::Corrupt("compte illisible".into()))?;
        Ok(serde_json::from_slice(&plain)?)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::vault::{serve_peer_at, sync_with, Ask, CreateOptions, Door, LinkOptions, NewItem, Unlock};
    use crate::{parse_invite, Credentials, KdfParams};
    use uuid::Uuid;

    fn create(path: &Path, password: Option<&str>, device: &Device, author: &str) -> Vault {
        let credentials = password.map(Credentials::password);
        let opts = CreateOptions { name: "c".into(), credentials, kdf: KdfParams::insecure_fast(), author: author.into() };
        Vault::create_on(path, opts, device.clone()).unwrap()
    }

    fn open(path: &Path, password: Option<&str>, device: &Device) -> Vault {
        let unlock = password.map_or(Unlock::None, |p| Unlock::Credentials(Credentials::password(p)));
        Vault::open_on(path, unlock, "x", device.clone()).unwrap()
    }

    fn write(v: &mut Vault, inv: Uuid, title: &str) -> Result<()> {
        v.add_item(inv, NewItem::text(title, "x"))?;
        v.save()
    }

    /// Every object of the file, opened, one after the other: what someone with the password reads.
    fn content(v: &mut Vault) -> Vec<u8> {
        let ids: Vec<Id> = v.table.keys().copied().collect();
        ids.into_iter().filter_map(|id| v.get(id).ok()).flat_map(|(_, d)| d).collect()
    }

    fn has(all: &[u8], what: &str) -> bool {
        all.windows(what.len()).any(|w| w == what.as_bytes())
    }

    #[test]
    fn a_recovery_key_reads_back_however_it_is_typed() {
        for _ in 0..200 {
            let k = AccountKey::random();
            let t = k.to_text();
            assert_eq!(t.len(), 7 + 9 * 5);
            for typed in [t.clone(), t.to_lowercase(), t.replace('-', " "), t[8..].replace('0', "o").replace('1', "l")] {
                assert_eq!(AccountKey::parse(&typed).unwrap().id(), k.id(), "{typed}");
            }
            let mut wrong: Vec<char> = t.chars().collect();
            let i = 8 + crypto::random_bytes::<1>()[0] as usize % 44;
            if wrong[i] != '-' {
                wrong[i] = if wrong[i] == '7' { '8' } else { '7' };
                assert!(AccountKey::parse(&wrong.iter().collect::<String>()).is_err());
            }
        }
        for bad in ["", "HUSHKEY", "HUSHKEY-ABCD", "é", &"U".repeat(36), &"0".repeat(500)] {
            assert!(AccountKey::parse(bad).is_err());
        }
    }

    /// The same key must give the same account in every version of Hush, for ever.
    #[test]
    fn the_computation_never_changes() {
        let k = AccountKey(Zeroizing::new([7; 20]));
        let inv = Uuid::from_u128(0x0123_4567_89ab_cdef_0123_4567_89ab_cdef);
        assert_eq!(k.to_text(), "HUSHKEY-0W3G-E1R7-0W3G-E1R7-0W3G-E1R7-0W3G-E1R7-1CFK");
        assert_eq!(hex(k.signing().verifying_key().as_bytes()), "0da11bffd3d6b1acb700804f36dc01dfef5516a945658aaa062d8e8f60b4ae93");
        assert_eq!(hex(&*k.derive(&format!("hush v2 enquete {inv} signature"))), "e47f240b542aaeca6ad9b5eca7071c48e7379d13513bbc22fcb461b21e452b15");
        assert_eq!(hex(&*k.derive(&format!("hush v2 enquete {inv} tor"))), "ee1827c048769b766e033290623fc22429920f354f266011533641b1b043b864");
    }

    #[test]
    fn the_file_says_nothing_of_the_account_and_the_key_alone_brings_it_back() {
        for password in [None, Some("pw")] {
            let dir = tempfile::tempdir().unwrap();
            let (path, sent) = (dir.path().join("a.hush"), dir.path().join("envoye.hush"));
            let (mac, friend, new_mac) = (Device::memory(), Device::memory(), Device::memory());
            mac.create_account("renard").unwrap();
            let mut a = create(&path, password, &mac, "ignoré");
            mac.set_photo(Some(b"photo")).unwrap();
            let inv = a.create_investigation("Piste").unwrap();
            a.set_sync_enabled(true).unwrap();
            a.create_link(inv, LinkOptions::default()).unwrap();
            write(&mut a, inv, "note").unwrap();
            let (me, here, address) = (a.identity().unwrap().key, a.identity_for(inv).unwrap().key, a.persona_onion(inv));
            assert_ne!(me, here);
            let key = mac.account_key().unwrap();
            let p = a.persona(inv).unwrap().clone();
            assert!(p.derived && a.root.accounts.is_empty() && a.root.identity.is_none() && a.root.sync.is_none());
            let code = a.sync.links[0].code.clone().unwrap();
            let all = content(&mut a);
            for secret in [&p.secret, &p.onion_secret, &a.sync.onion_secret, &code, &me, &*key, &B64.encode(b"photo"), &AccountKey::parse(&key).unwrap().id()] {
                assert!(!has(&all, secret));
            }
            assert!(has(&all, "Piste") && has(&all, &here), "the investigation itself is there");
            drop(a);
            std::fs::copy(&path, &sent).unwrap();

            // someone else: reads, is nobody there
            friend.create_account("hibou").unwrap();
            let mut b = open(&sent, password, &friend);
            assert_eq!((b.identity().unwrap().name.as_str(), b.my_role(inv).unwrap()), ("hibou", None));
            assert!(write(&mut b, inv, "intrus").is_err() && b.photo().unwrap().is_none());
            drop(b);

            // the same person on a new device, with the key alone
            new_mac.restore_account(&key.to_lowercase(), None, "").unwrap();
            assert_eq!(new_mac.account().unwrap().unwrap().identity.key, me, "before any file is opened");
            let mut c = open(&sent, password, &new_mac);
            assert_eq!(c.identity().unwrap().name, "renard", "the investigation knows the name");
            assert_eq!((c.my_role(inv).unwrap(), c.identity_for(inv).unwrap().key), (Some(Role::Owner), here.clone()));
            write(&mut c, inv, "de retour").unwrap();
            c.set_sync_enabled(true).unwrap();
            assert_eq!(c.persona_onion(inv), address, "the others still find me");
            let info = new_mac.account().unwrap().unwrap();
            assert!(info.key_noted && !info.needs_backup);
        }
    }

    #[test]
    fn one_account_for_every_vault() {
        let dir = tempfile::tempdir().unwrap();
        let mac = Device::memory();
        mac.create_account("renard").unwrap();
        assert!(mac.create_account("autre").is_err());
        let mut a = create(&dir.path().join("a.hush"), None, &mac, "x");
        let mut b = create(&dir.path().join("b.hush"), None, &mac, "x");
        assert_eq!(a.identity().unwrap().key, b.identity().unwrap().key);
        let (one, two) = (a.create_investigation("un").unwrap(), b.create_investigation("deux").unwrap());
        assert_ne!(a.identity_for(one).unwrap().key, b.identity_for(two).unwrap().key, "nothing links them");
        a.set_identity_name("goupil").unwrap();
        b.reload_account().unwrap();
        assert_eq!(b.identity().unwrap().name, "goupil");
        assert_eq!(b.my_role(two).unwrap(), Some(Role::Owner));
    }

    fn session(client: &Mutex<Vault>, server: &Mutex<Vault>, ask: Ask, inv: Uuid) -> Result<()> {
        let (x, y) = std::os::unix::net::UnixStream::pair().unwrap();
        std::thread::scope(|s| {
            let served = s.spawn(move || serve_peer_at(server, y, Door::Investigation(inv)));
            let r = sync_with(client, x, ask).map(|_| ());
            let _ = served.join().unwrap();
            r
        })
    }

    /// No copy of the file: another member's link is enough to be the same person again.
    #[test]
    fn a_link_finds_a_restored_member_again() {
        let dir = tempfile::tempdir().unwrap();
        let (fox, owl, owl2) = (Device::memory(), Device::memory(), Device::memory());
        fox.create_account("renard").unwrap();
        owl.create_account("hibou").unwrap();
        let mut a = create(&dir.path().join("a.hush"), None, &fox, "x");
        let inv = a.create_investigation("Piste").unwrap();
        a.set_sync_enabled(true).unwrap();
        let token = |a: &mut Vault, role| {
            let id = a.create_link(inv, LinkOptions { role, ..LinkOptions::default() }).unwrap();
            let code = a.links(inv).into_iter().find(|l| l.id == id).unwrap().code.unwrap();
            (id, parse_invite(&code).unwrap().1)
        };
        let (_, first) = token(&mut a, Role::Admin);
        let a = Mutex::new(a);
        let b = Mutex::new(create(&dir.path().join("b.hush"), None, &owl, "x"));
        session(&b, &a, Ask::Join(first), inv).unwrap();
        let here = b.lock().unwrap().identity_for(inv).unwrap().key;
        assert_eq!(b.lock().unwrap().my_role(inv).unwrap(), Some(Role::Admin));
        drop(b);

        owl2.restore_account(&owl.account_key().unwrap(), None, "").unwrap();
        let c = Mutex::new(create(&dir.path().join("c.hush"), None, &owl2, "x"));
        let (id, again) = token(&mut a.lock().unwrap(), Role::Reader);
        session(&c, &a, Ask::Join(again), inv).unwrap();
        let mut c = c.into_inner().unwrap();
        assert_eq!((c.identity_for(inv).unwrap().key, c.my_role(inv).unwrap()), (here, Some(Role::Admin)), "same key, same rights");
        let mut a = a.into_inner().unwrap();
        assert_eq!(a.links(inv).into_iter().find(|l| l.id == id).unwrap().uses, 0, "already in: the link is not used");
        assert_eq!(a.members_view(inv).unwrap().members.len(), 2);
        write(&mut c, inv, "de retour").unwrap();
    }

    /// Puts an account back in the file as past versions did, with random keys: sealed with `key`,
    /// or in the clear. Several copies, as each change added one.
    fn put_back(v: &mut Vault, key: Option<&AccountKey>, inv: Uuid) -> (String, String) {
        let old = SigningKey::from_bytes(&crypto::random_bytes());
        let old_key = hex(old.verifying_key().as_bytes());
        let mut p = v.persona(inv).unwrap().clone();
        p.derived = false;
        let ident = |name: &str| Identity {
            name: name.into(),
            secret: B64.encode(old.to_bytes()),
            created: Utc::now(),
            photo: Some(B64.encode(b"photo")),
            key_noted: true,
            personas: vec![p.clone()],
            extra: Default::default(),
        };
        let sync = SyncState { enabled: true, onion_secret: "secret-onion".into(), ..Default::default() };
        let seal = |v: &mut Vault, k: &AccountKey, part: &str, plain: Vec<u8>| {
            let mut aad = format!("hush v1 compte {part} ").into_bytes();
            aad.extend_from_slice(&v.header.vault_id());
            let (nonce, ct) = crypto::seal(&k.derive("hush v1 compte"), &aad, &plain);
            v.put(None, kind::ACCOUNT, &[&nonce[..], &ct].concat()).unwrap()
        };
        for name in ["brouillon", "renard"] {
            match key {
                Some(k) => {
                    let identity = seal(v, k, "identite", serde_json::to_vec(&ident(name)).unwrap());
                    let sync = Some(seal(v, k, "synchro", serde_json::to_vec(&sync).unwrap()));
                    v.root.accounts = vec![AccountRef { id: k.id(), identity, sync, extra: Default::default() }];
                }
                None => {
                    v.root.identity = Some(v.put_json(None, kind::IDENTITY, &ident(name)).unwrap());
                    v.root.sync = Some(v.put_json(None, kind::SYNC, &sync).unwrap());
                }
            }
        }
        v.root_dirty = true;
        v.write_root().unwrap();
        (old_key, B64.encode(old.to_bytes()))
    }

    fn accounts_inside(v: &mut Vault) -> usize {
        let ids: Vec<Id> = v.table.keys().copied().collect();
        ids.into_iter().filter(|id| matches!(v.get(*id), Ok((kind::IDENTITY | kind::SYNC | kind::ACCOUNT, _)))).count()
    }

    #[test]
    fn an_account_inside_a_file_moves_out() {
        for sealed in [true, false] {
            let dir = tempfile::tempdir().unwrap();
            let path = dir.path().join("a.hush");
            let mut v = create(&path, None, &Device::memory(), "x");
            let inv = v.create_investigation("Piste").unwrap();
            let here = v.key_for(inv).unwrap();
            let k = AccountKey::random();
            // the face there was made at random, before
            let (old_key, secret) = put_back(&mut v, sealed.then_some(&k), inv);
            // in the clear, two equal copies are one object
            assert_eq!(accounts_inside(&mut v), if sealed { 4 } else { 3 });
            let wiped: Vec<(u64, usize)> = {
                let table = v.table.clone();
                let mut at = Vec::new();
                for (id, l) in table {
                    if matches!(v.get(id), Ok((kind::IDENTITY | kind::SYNC | kind::ACCOUNT, _))) {
                        at.push((l.at + crate::store::REC_HEAD, v.store.read_meta(l.at).unwrap().len as usize));
                    }
                }
                at
            };
            drop(v);
            let before = dir.path().join("avant.hush");
            std::fs::copy(&path, &before).unwrap();

            let mac = Device::memory();
            if sealed {
                mac.write(&format!("{}.key", k.id()), &k.to_text()).unwrap();
                assert!(mac.converting());
            }
            for _ in 0..2 {
                let mut v = open(&path, None, &mac);
                assert_eq!((v.identity().unwrap().name.as_str(), v.my_key().unwrap()), ("renard", old_key.clone()));
                assert_eq!((v.key_for(inv).unwrap(), v.my_role(inv).unwrap()), (here.clone(), Some(Role::Owner)));
                assert!(v.sync.enabled && v.sync.onion_secret == "secret-onion" && v.photo().unwrap().unwrap() == b"photo");
                assert!(v.root.accounts.is_empty() && v.root.identity.is_none() && v.root.sync.is_none());
                assert_eq!(accounts_inside(&mut v), 0);
                write(&mut v, inv, "encore").unwrap();
            }
            let bytes = std::fs::read(&path).unwrap();
            for (at, len) in wiped {
                assert!(bytes[at as usize..at as usize + len].iter().all(|b| *b == 0));
            }
            let info = mac.account().unwrap().unwrap();
            assert!(info.needs_backup && !info.saved && !mac.converting());
            assert_eq!(info.key_noted, sealed, "the key already written down stays the right one");
            if sealed {
                assert_eq!(*mac.account_key().unwrap(), k.to_text());
                // and it still opens a copy made before the move, on another device
                let other = Device::memory();
                other.restore_account(&k.to_text(), None, "").unwrap();
                let mut v = open(&before, None, &other);
                assert_eq!((v.identity().unwrap().name.as_str(), v.key_for(inv).unwrap()), ("renard", here.clone()));
            }

            // elsewhere: the key alone does not know these keys, the backup does
            let key = mac.account_key().unwrap();
            let save = dir.path().join("compte.hushcompte");
            mac.save_backup(&save).unwrap();
            assert!(mac.account().unwrap().unwrap().saved);
            let raw = std::fs::read(&save).unwrap();
            assert!(!has(&raw, &secret) && !has(&raw, "renard"));
            let other = Device::memory();
            other.restore_account(&key, None, "moi").unwrap();
            assert_eq!(open(&path, None, &other).my_role(inv).unwrap(), None);
            assert!(other.restore_account(&AccountKey::random().to_text(), Some(&save), "").is_err());
            assert!(other.restore_account(&key, Some(&path), "").is_err(), "not a backup");
            other.restore_account(&key, Some(&save), "").unwrap();
            let mut v = open(&path, None, &other);
            assert_eq!((v.identity().unwrap().name.as_str(), v.my_role(inv).unwrap()), ("renard", Some(Role::Owner)));
            assert!(v.photo().unwrap().is_some());
            write(&mut v, inv, "depuis l'autre").unwrap();
        }
    }

    /// Stopped after some copies were erased: the rest goes at the next opening.
    #[test]
    fn an_interrupted_move_is_finished() {
        for sealed in [true, false] {
            let dir = tempfile::tempdir().unwrap();
            let path = dir.path().join("a.hush");
            let mac = Device::memory();
            let k = AccountKey::random();
            mac.write(&format!("{}.key", k.id()), &k.to_text()).unwrap();
            let mut v = create(&path, None, &Device::memory(), "x");
            let inv = v.create_investigation("Piste").unwrap();
            put_back(&mut v, sealed.then_some(&k), inv);
            drop(v);
            let copy = dir.path().join("b.hush");
            std::fs::copy(&path, &copy).unwrap();
            drop(open(&path, None, &mac));
            // the same file, where only the last copy was erased
            let mut v = open(&copy, None, &Device::PerVault);
            let last = if sealed { v.root.accounts[0].identity } else { continue };
            let at = v.table[&last].at;
            v.store.wipe(at).unwrap();
            drop(v);
            let mut v = open(&copy, None, &mac);
            assert_eq!(accounts_inside(&mut v), 0);
            assert!(v.root.accounts.is_empty() && v.my_role(inv).unwrap() == Some(Role::Owner));
        }
    }

    /// An account someone else sealed in a file is not ours to take, nor to erase.
    #[test]
    fn someone_elses_account_is_left_alone() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("a.hush");
        let mut v = create(&path, None, &Device::memory(), "x");
        let inv = v.create_investigation("Piste").unwrap();
        put_back(&mut v, Some(&AccountKey::random()), inv);
        drop(v);
        let mac = Device::memory();
        mac.create_account("hibou").unwrap();
        let mut v = open(&path, None, &mac);
        assert_eq!((v.identity().unwrap().name.as_str(), v.my_role(inv).unwrap()), ("hibou", None));
        assert_eq!((v.root.accounts.len(), accounts_inside(&mut v)), (1, 4));
    }

    #[test]
    fn the_account_is_kept_in_a_private_folder() {
        let dir = tempfile::tempdir().unwrap();
        let home = dir.path().join("maison/comptes");
        let device = Device::Folder(home.clone());
        assert!(device.account().unwrap().is_none() && !device.converting());
        device.create_account("renard").unwrap();
        let path = dir.path().join("a.hush");
        let me = create(&path, None, &device, "x").identity().unwrap().key;
        let mut v = open(&path, None, &device);
        assert_eq!(v.identity().unwrap().key, me);
        let inv = v.create_investigation("Piste").unwrap();
        v.set_sync_enabled(true).unwrap();
        let key = device.account_key().unwrap();
        let id = AccountKey::parse(&key).unwrap().id();
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = |p: &Path| std::fs::metadata(p).unwrap().permissions().mode() & 0o777;
            assert_eq!((mode(&home), mode(&home.join(&id))), (0o700, 0o700));
            let files: Vec<_> = std::fs::read_dir(home.join(&id)).unwrap().map(|f| f.unwrap().path()).collect();
            assert_eq!(files.len(), 2, "the account, and what it has in this vault");
            assert!(files.iter().all(|f| mode(f) == 0o600) && mode(&home.join(CURRENT)) == 0o600);
        }
        drop(v);

        // another account in its place: the first is still there, and its key brings it back
        device.restore_account(&AccountKey::random().to_text(), None, "hibou").unwrap();
        assert_eq!(open(&path, None, &device).my_role(inv).unwrap(), None);
        device.restore_account(&key, None, "").unwrap();
        let mut v = open(&path, None, &device);
        assert_eq!((v.identity().unwrap().name.as_str(), v.my_role(inv).unwrap()), ("renard", Some(Role::Owner)));
        assert!(v.sync.enabled);
        drop(v);

        // an account that cannot be read is an error, never a new account in its place
        std::fs::write(home.join(&id).join("compte.json"), "{").unwrap();
        assert!(device.account().is_err() && device.create_account("x").is_err());
        assert!(Vault::open_on(&path, Unlock::None, "x", device).is_err());
        std::fs::write(dir.path().join("bloque"), "").unwrap();
        assert!(Device::Folder(dir.path().join("bloque/comptes")).create_account("x").is_err());
        assert!(safe("../x").is_err() && safe("").is_err());
    }
}
