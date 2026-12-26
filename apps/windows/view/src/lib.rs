//! What the Windows app does with a vault: shows its projects, and changes them. Every change is saved
//! at once, signed with this device's account, like on the Mac.

pub mod copies;
mod ip;
mod members;
mod net;

use std::collections::BTreeMap;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard};

use copies::Copies;
use hush_core::strength::{estimate, Strength};
use hush_core::{clean_fields, fingerprint, CreateOptions, Credentials, Error, HeaderInfo, Id, Item, ItemKind, NewItem, Role, Unlock, Vault, VersionInfo};
pub use ip::ip_file;
pub use hush_core::{area, atlas, cities_in, sights, Card, Wanted, Device, Field, KdfParams, LinkOptions, Looked, Pick, Reading};
pub use members::{Decision, Manual};
pub use net::Tor;
pub use hush_core::fold;
pub use hush_streets as streets;
pub use hush_update as update;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use uuid::Uuid;

/// Larger files are not read just to show a small picture.
const PICTURE_MAX: u64 = 40 << 20;
/// Nor longer texts, to read them in the app.
const TEXT_MAX: u64 = 8 << 20;
const PDF_MAX: u64 = 128 << 20;
/// The page holds a whole video while it plays.
const VIDEO_MAX: u64 = 256 << 20;

/// An error as the screen receives it: a stable code, and the core's French message to translate.
#[derive(Debug, Serialize)]
pub struct Fail {
    pub code: &'static str,
    pub message: String,
}

/// Every entry says its order, a card's settings too: the Mac app up to 0.1.0 skips those that don't.
fn put(v: &mut Vault, inv: Uuid, mut elements: Vec<Value>) -> hush_core::Result<()> {
    for e in elements.iter_mut().filter_map(Value::as_object_mut) {
        e.entry("z").or_insert(json!(0));
    }
    v.board_put(inv, elements)
}

/// By its name too: not every kind of video has its type written in the vault.
fn is_video(name: &str, mime: &str) -> bool {
    let end = name.rsplit_once('.').map(|(_, e)| e.to_lowercase()).unwrap_or_default();
    mime.starts_with("video/") || ["mp4", "m4v", "mov", "webm", "mkv", "3gp"].contains(&end.as_str())
}

impl Fail {
    fn new(code: &'static str, message: &str) -> Self {
        Self { code, message: message.into() }
    }
}

impl From<Error> for Fail {
    fn from(e: Error) -> Self {
        Self { code: e.code(), message: e.to_string() }
    }
}

impl From<hush_explore::Fault> for Fail {
    fn from(f: hush_explore::Fault) -> Self {
        Self { code: f.code(), message: f.message() }
    }
}

impl From<std::io::Error> for Fail {
    fn from(e: std::io::Error) -> Self {
        Error::from(e).into()
    }
}

impl From<serde_json::Error> for Fail {
    fn from(e: serde_json::Error) -> Self {
        Error::from(e).into()
    }
}

type R<T> = Result<T, Fail>;

/// What the file says of itself. On Windows a vault opened by another program cannot even be read:
/// that must not be told as « not a vault ».
fn header(path: &Path) -> R<HeaderInfo> {
    match hush_core::info(path) {
        Err(Error::NotAHush) if matches!(std::fs::File::open(path)?.try_lock_shared(), Err(std::fs::TryLockError::WouldBlock)) => Err(Error::Locked.into()),
        other => Ok(other?),
    }
}

fn credentials(password: String, keyfile: Option<String>) -> R<Credentials> {
    let c = Credentials::password(password);
    Ok(match keyfile {
        Some(k) => c.with_keyfile(std::fs::read(k)?),
        None => c,
    })
}

/// « null » empties the detail; a detail that is not sent stays as it is.
fn given<'de, D: serde::Deserializer<'de>>(d: D) -> Result<Option<Option<String>>, D::Error> {
    Option::<String>::deserialize(d).map(|x| Some(x.filter(|x| !x.is_empty())))
}

/// What the edit window changed on a card, and only that.
#[derive(Debug, Default, Deserialize)]
#[serde(default, deny_unknown_fields)]
pub struct Patch {
    title: Option<String>,
    #[serde(deserialize_with = "given")]
    text: Option<Option<String>>,
    #[serde(deserialize_with = "given")]
    url: Option<Option<String>>,
    url_at: Option<u32>,
    #[serde(deserialize_with = "given")]
    source: Option<Option<String>>,
    entity_type: Option<String>,
    #[serde(deserialize_with = "given")]
    color: Option<Option<String>>,
    tags: Option<Vec<String>>,
    fields: Option<Vec<Field>>,
    starred: Option<bool>,
}

impl Patch {
    fn apply(self, i: &mut Item) {
        if let Some(x) = self.title {
            i.title = x;
        }
        if let Some(x) = self.text {
            i.text = x;
        }
        if let Some(x) = self.url {
            i.url = x;
        }
        if let Some(x) = self.source {
            i.source = x;
        }
        if let Some(x) = self.entity_type {
            i.entity_type = Some(x);
        }
        if let Some(x) = self.color {
            i.color = x;
        }
        if let Some(x) = self.tags {
            i.tags = x;
        }
        if let Some(x) = self.starred {
            i.starred = x;
        }
        if let Some(x) = self.fields {
            i.fields = clean_fields(x);
            // the place of the link goes with the list of details
            i.url_at = self.url_at;
        }
    }
}

/// One thing done to a project. Several sent together make one version.
#[derive(Debug, Deserialize)]
#[serde(tag = "op", rename_all = "snake_case")]
pub enum Step {
    /// A new card, at its place, reached from another one when `from` says so.
    Add { kind: ItemKind, patch: Patch, x: f64, y: f64, from: Option<Uuid> },
    /// On the graph, in a folder, or `aside`: on the page of files only, until someone puts it on the graph.
    AddFile { path: String, #[serde(default)] x: f64, #[serde(default)] y: f64, folder: Option<Uuid>, #[serde(default)] aside: bool },
    Update { item: Uuid, patch: Patch },
    /// To the trash.
    Delete { item: Uuid },
    /// The picture of a card: an image of the project, a file of this device, or none.
    Photo { item: Uuid, photo: Option<Uuid>, path: Option<String> },
    /// Out of the trash.
    Undelete { item: Uuid },
    Move { item: Uuid, x: f64, y: f64 },
    Link { from: Uuid, to: Uuid },
    Relabel { from: Uuid, to: Uuid, label: String },
    Reverse { from: Uuid, to: Uuid },
    Unlink { from: Uuid, to: Uuid },
    /// At the end of the project's report, the note where cards are gathered; the first one makes it.
    Report { title: String, text: String, x: f64, y: f64 },
    BoardPut { elements: Vec<Value> },
    BoardRemove { ids: Vec<String> },
    /// Back to an earlier version, as a new one: how undoing works.
    /// `from`: the version seen when asking; refused if a member sent something since, which this would undo.
    Restore {
        version: String,
        #[serde(default)]
        from: Option<String>,
    },
    /// A name on a version, to find it again.
    Tag { name: String, version: String },
    /// Two people changed the same thing: keep what is here, or take the other one.
    Resolve { item: Uuid, theirs: bool },
}

/// The vault on screen, one at a time, and the account that signs what is changed.
pub struct Session {
    device: Device,
    /// Tor answers members with the same vault, hence its own lock.
    vault: Mutex<Option<Arc<Mutex<Vault>>>>,
    /// Tor, while it runs. Always locked before `vault`.
    net: Mutex<Option<Arc<hush_net::Net>>>,
    copies: Mutex<Option<Copies>>,
    explorer: hush_explore::Explorer,
}

impl Session {
    pub fn new(device: Device) -> Self {
        Self { device, vault: Mutex::default(), net: Mutex::default(), copies: Mutex::default(), explorer: Default::default() }
    }

    /// The account of this device. None: nothing can be changed before one is made.
    pub fn account(&self) -> R<Value> {
        Ok(json!(self.device.account()?))
    }

    pub fn create_account(&self, name: &str) -> R<Value> {
        self.device.create_account(name)?;
        self.account_changed()
    }

    /// What the file says of itself before any password.
    pub fn info(path: &str) -> R<Value> {
        let p = Path::new(path);
        Ok(json!({
            "path": path,
            "name": p.file_stem().map(|s| s.to_string_lossy()),
            "folder": folder(p),
            "header": header(p)?,
        }))
    }

    /// `pieces`: of the recovery code, in the place of the password.
    pub fn open(&self, path: &str, password: Option<String>, keyfile: Option<String>, pieces: Option<Vec<String>>) -> R<Value> {
        let mut net = self.net();
        let mut held = self.held();
        // the file of the vault on screen is let go first: it may be the same one
        let_go(&mut net, &mut held);
        // a share or a backup is not opened like a vault: its projects are added to one
        if header(Path::new(path))?.purpose != "vault" {
            return Err(Fail::new("not_a_vault", "ce fichier n'est pas un coffre"));
        }
        let unlock = match (pieces, password) {
            (Some(p), _) => Unlock::Recovery(p),
            (None, Some(pw)) => Unlock::Credentials(credentials(pw, keyfile)?),
            (None, None) => Unlock::None,
        };
        let v = Vault::open_on(Path::new(path), unlock, "", self.device.clone())?;
        if v.is_backup() {
            // working in it would leave the only copy open to changes
            return Err(Fail::new("not_a_vault", "ce fichier n'est pas un coffre"));
        }
        let mut v = lock(held.insert(Arc::new(Mutex::new(v))))?;
        Ok(list(&mut v))
    }

    /// A new vault, opened at once. No password: compressed and versioned, but anyone can read it.
    pub fn create(&self, path: &str, name: &str, password: Option<String>, kdf: KdfParams) -> R<Value> {
        let me = self.device.account()?.ok_or_else(no_account)?;
        if password.as_ref().is_some_and(|p| p.is_empty()) {
            return Err(Error::Invalid("mot de passe vide".into()).into());
        }
        let mut net = self.net();
        let mut held = self.held();
        let_go(&mut net, &mut held);
        let o = CreateOptions { name: name.into(), credentials: password.map(|p| credentials(p, None)).transpose()?, kdf, author: me.identity.name };
        let mut v = lock(held.insert(Arc::new(Mutex::new(Vault::create_on(Path::new(path), o, self.device.clone())?))))?;
        Ok(list(&mut v))
    }

    /// One's name, the same key and past.
    pub fn set_name(&self, name: &str) -> R<Value> {
        self.device.set_name(name)?;
        self.account_changed()
    }

    pub fn photo(&self) -> R<Vec<u8>> {
        Ok(self.device.photo()?.unwrap_or_default())
    }

    /// A small JPEG, drawn again by the screen so that nothing else of the file comes along. Empty: none.
    pub fn set_photo(&self, photo: &[u8]) -> R<Value> {
        if !photo.is_empty() && !photo.starts_with(&[0xFF, 0xD8, 0xFF]) {
            return Err(Error::Invalid("photo illisible".into()).into());
        }
        self.device.set_photo(Some(photo).filter(|p| !p.is_empty()))?;
        self.account_changed()
    }

    pub fn share_photo(&self, on: bool) -> R<Value> {
        self.device.set_photo_shared(on)?;
        self.account_changed()
    }

    fn account_changed(&self) -> R<Value> {
        if self.held().is_some() {
            self.with(|v| Ok(v.reload_account()?))?;
        }
        self.account()
    }

    /// One's name in this project only.
    pub fn set_name_here(&self, inv: Uuid, name: &str) -> R<Value> {
        self.with(|v| {
            v.set_persona_name(inv, Some(name.into()))?;
            v.save()?;
            Ok(json!(v.identity_for(inv)?))
        })
    }

    pub fn rename_vault(&self, name: &str) -> R<Value> {
        let name = name.trim();
        if name.is_empty() {
            return Err(Error::Invalid("nom vide".into()).into());
        }
        self.with(|v| {
            v.rename(name);
            v.save()?;
            Ok(list(v))
        })
    }

    /// A new password, or the first one of a vault that has none, which is then encrypted with `kdf`.
    pub fn change_password(&self, password: String, kdf: KdfParams) -> R<Value> {
        if !estimate(&password).acceptable {
            return Err(Error::Invalid("mot de passe trop faible".into()).into());
        }
        self.with(|v| {
            let (h, c) = (v.header_info(), Credentials::password(password));
            if h.encrypted {
                v.change_credentials(&c, KdfParams { mem_kib: h.kdf_mem_kib, passes: h.kdf_passes, lanes: h.kdf_lanes })?;
            } else {
                v.encrypt(&c, kdf)?;
            }
            Ok(list(v))
        })
    }

    pub fn projects(&self) -> R<Value> {
        self.with(|v| Ok(list(v)))
    }

    pub fn create_project(&self, title: &str) -> R<Uuid> {
        self.signed()?;
        self.with(|v| {
            let inv = v.create_investigation(title)?;
            v.save()?;
            Ok(inv)
        })
    }

    /// The projects in a file that is not the vault: a backup with its password, or a share with its
    /// code, and what would become of each here. Changes nothing.
    pub fn look_into(&self, path: &str, secret: &str) -> R<Value> {
        self.signed()?;
        header(Path::new(path))?;
        self.with(|v| Ok(json!(v.look_into(Path::new(path), secret)?)))
    }

    /// Takes the projects chosen. From one's own backup, one's place in them comes too.
    pub fn receive(&self, path: &str, secret: &str, picks: Vec<Pick>) -> R<Value> {
        self.signed()?;
        header(Path::new(path))?;
        self.with(|v| Ok(json!(v.receive_picked(Path::new(path), secret, &picks)?)))
    }

    pub fn rename_project(&self, inv: Uuid, title: &str) -> R<Value> {
        self.signed()?;
        self.with(|v| {
            v.set_investigation(inv, Some(title.into()), None, None, None)?;
            v.save()?;
            Ok(list(v))
        })
    }

    /// Out of this vault only: the other members keep their copy.
    pub fn delete_project(&self, inv: Uuid) -> R<Value> {
        self.with(|v| {
            v.delete_investigation(inv)?;
            v.save()?;
            Ok(list(v))
        })
    }

    /// Writes projects, with this account's place in each, into a file `password` opens.
    pub fn back_up(&self, invs: &[Uuid], path: &str, password: &str, kdf: KdfParams) -> R<()> {
        self.signed()?;
        // the core takes « none » for « all »
        if invs.is_empty() {
            return Err(Error::Invalid("choisis au moins un projet".into()).into());
        }
        if !estimate(password).acceptable {
            return Err(Error::Invalid("mot de passe trop faible".into()).into());
        }
        self.with(|v| Ok(v.back_up(invs, Path::new(path), password, kdf).map(|_| ())?))
    }

    /// Writes projects into a file for someone else, and gives the code that opens it, kept nowhere.
    pub fn share(&self, invs: &[Uuid], path: &str, kdf: KdfParams) -> R<String> {
        self.signed()?;
        self.with(|v| Ok(v.share_many(invs, Path::new(path), kdf)?))
    }

    pub fn strength(password: &str) -> Strength {
        estimate(password)
    }

    pub fn project(&self, inv: Uuid) -> R<Value> {
        let someone = self.device.account()?.is_some();
        self.with(|v| state(v, inv, someone))
    }

    /// The cards of the vault that already have one of these values, this project's first.
    pub fn same(&self, inv: Uuid, values: &[Looked], except: Option<Uuid>) -> R<Value> {
        self.with(|v| Ok(json!(v.same(inv, values, except)?)))
    }

    /// The dates of a project, the oldest first, then those that were not understood.
    pub fn timeline(&self, inv: Uuid, how: Reading) -> R<Value> {
        self.with(|v| Ok(json!(v.timeline(inv, how)?)))
    }

    /// What the timeline will understand of details being written; null for those that hold no date.
    pub fn read_dates(dates: &[Field], how: Reading) -> Value {
        json!(dates.iter().map(|d| hush_core::read_date(&d.name, &d.value, how)).collect::<Vec<_>>())
    }

    /// Where the cards of a project are, then the details that were not understood.
    pub fn places(&self, inv: Uuid, lang: &str) -> R<Value> {
        self.with(|v| Ok(json!(v.places(inv, lang)?)))
    }

    /// Every version, the newest first, each with the four characters of the key that signed it.
    pub fn history(&self, inv: Uuid) -> R<Value> {
        self.with(|v| Ok(v.history(inv)?.iter().map(told).collect()))
    }

    /// What changed since a version.
    pub fn diff(&self, inv: Uuid, from: &str) -> R<Value> {
        let from = version(from)?;
        self.with(|v| Ok(json!(v.diff(inv, from, None)?)))
    }

    /// The versions where a card changed, with the title it had then; none: it was not there.
    pub fn item_history(&self, inv: Uuid, item: Uuid) -> R<Value> {
        self.with(|v| Ok(v.item_history(inv, item)?.iter().map(|(x, i)| json!({ "version": told(x), "title": i.as_ref().map(|i| &i.title) })).collect()))
    }

    /// The last change of one value of a card, or of its address when there is no name: what it was
    /// before, who changed it and when. Null: it never changed.
    pub fn value_history(&self, inv: Uuid, item: Uuid, name: Option<String>) -> R<Value> {
        let value = |i: &Option<Item>| match &name {
            None => i.as_ref()?.url.clone(),
            Some(n) => i.as_ref()?.fields.iter().find(|f| f.name == *n).map(|f| f.value.clone()),
        };
        self.with(|v| {
            let list = v.item_history(inv, item)?;
            let last = list.windows(2).find(|w| value(&w[0].1) != value(&w[1].1));
            Ok(last.map_or(Value::Null, |w| {
                let mut out = told(&w[0].0);
                out["before"] = json!(value(&w[1].1));
                out
            }))
        })
    }

    /// Does the steps, saves, and gives the project as it is now. When one fails, those before it are
    /// kept: `failed` says why, and `unsaved` whether the file is behind the screen.
    pub fn change(&self, inv: Uuid, steps: Vec<Step>) -> R<Value> {
        self.signed()?;
        self.with(|v| {
            // before anything: linking does not check the role by itself
            if !writable(v, inv)? {
                return Err(Fail::new("refused", "tu ne peux pas modifier ce projet"));
            }
            let before = v.history(inv)?.first().map(|h| h.id);
            let mut added = Vec::new();
            let mut done = Ok(());
            for s in steps {
                done = step(v, inv, s, &mut added);
                if done.is_err() {
                    break;
                }
            }
            let saved = v.save().map_err(Fail::from);
            let mut out = state(v, inv, true)?;
            out["added"] = json!(added);
            // what a member sent meanwhile is in it
            out["before"] = json!(before);
            out["unsaved"] = json!(saved.is_err() || v.is_dirty());
            out["failed"] = json!(done.and(saved).err());
            Ok(out)
        })
    }

    /// The services someone connected, and what they answer: see `hush_explore::Explorer::answer`. Waits on the network.
    pub fn explore(&self, ask: &Value) -> R<Value> {
        if ["add", "photo"].contains(&ask["op"].as_str().unwrap_or_default()) {
            self.signed()?;
            let inv: Uuid = serde_json::from_value(ask["inv"].clone())?;
            if !self.with(|v| writable(v, inv))? {
                return Err(Fail::new("refused", "tu ne peux pas modifier ce projet"));
            }
        }
        let (net, v) = (self.net().clone(), self.held().clone().ok_or_else(closed)?);
        Ok(self.explorer.answer(&v, net, ask)?)
    }

    /// Whether something is still only in memory, after a save that failed.
    pub fn unsaved(&self) -> bool {
        self.with(|v| Ok(v.is_dirty())).unwrap_or(false)
    }

    /// The bytes of an image, for its card. Kept in memory only.
    pub fn picture(&self, inv: Uuid, item: Uuid) -> R<Vec<u8>> {
        self.with(|v| {
            let f = v.item(inv, item)?.file.ok_or_else(|| Fail::new("not_found", "cet élément n'a pas de fichier"))?;
            if f.size > PICTURE_MAX {
                return Err(Fail::new("too_big", "fichier trop gros pour un aperçu"));
            }
            if !f.mime.starts_with("image/") {
                return Err(Fail::new("invalid", "pas d'aperçu pour ce fichier"));
            }
            let mut out = Vec::with_capacity(f.size as usize);
            v.read_file(inv, item, &mut out)?;
            Ok(out)
        })
    }

    /// The bytes of a text, a PDF or a video, to read it in the app. Kept in memory only.
    pub fn content(&self, inv: Uuid, item: Uuid) -> R<Vec<u8>> {
        self.with(|v| {
            let f = v.item(inv, item)?.file.ok_or_else(|| Fail::new("not_found", "cet élément n'a pas de fichier"))?;
            if f.size > if f.mime == "application/pdf" { PDF_MAX } else if is_video(&f.name, &f.mime) { VIDEO_MAX } else { TEXT_MAX } {
                return Err(Fail::new("too_big", "fichier trop gros pour un aperçu"));
            }
            let mut out = Vec::with_capacity(f.size as usize);
            v.read_file(inv, item, &mut out)?;
            Ok(out)
        })
    }

    /// A copy to open with its own app, removed when the vault closes.
    pub fn copy(&self, inv: Uuid, item: Uuid) -> R<PathBuf> {
        self.with(|v| {
            let f = v.item(inv, item)?.file.ok_or_else(|| Fail::new("not_found", "cet élément n'a pas de fichier"))?;
            let name = copies::safe_name(&f.name);
            if !copies::only_shows(&name) {
                return Err(Fail::new("may_run", "ce type de fichier ne s'ouvre pas depuis Hush"));
            }
            let mut c = self.copies.lock().unwrap_or_else(|p| p.into_inner());
            if c.is_none() {
                *c = Some(Copies::new()?);
            }
            let to = c.as_ref().unwrap().place(&name)?;
            write_out(v, inv, item, &to)?;
            Ok(to)
        })
    }

    /// The name to propose for an exported file.
    pub fn file_name(&self, inv: Uuid, item: Uuid) -> R<String> {
        self.with(|v| {
            let i = v.item(inv, item)?;
            Ok(copies::safe_name(&i.file.map_or(i.title, |f| f.name)))
        })
    }

    /// Writes a file out of the vault. What was at `path` is replaced only once all is written.
    pub fn export(&self, inv: Uuid, item: Uuid, path: &str) -> R<()> {
        let to = Path::new(path);
        self.with(|v| {
            if let (Ok(a), Ok(b)) = (to.canonicalize(), v.path().canonicalize()) {
                if a == b {
                    return Err(Error::Invalid("choisis un autre nom : c'est le fichier du coffre ouvert".into()).into());
                }
            }
            let part = to.with_file_name(format!(".hush-{}.tmp", Uuid::new_v4()));
            write_out(v, inv, item, &part).and_then(|()| Ok(std::fs::rename(&part, to)?)).inspect_err(|_| {
                let _ = std::fs::remove_file(&part);
            })
        })
    }

    pub fn close(&self) {
        self.explorer.close();
        let_go(&mut self.net(), &mut self.held());
        *self.copies.lock().unwrap_or_else(|p| p.into_inner()) = None;
    }

    fn held(&self) -> MutexGuard<'_, Option<Arc<Mutex<Vault>>>> {
        self.vault.lock().unwrap_or_else(|p| p.into_inner())
    }

    fn net(&self) -> MutexGuard<'_, Option<Arc<hush_net::Net>>> {
        self.net.lock().unwrap_or_else(|p| p.into_inner())
    }

    fn signed(&self) -> R<()> {
        self.device.account()?.map(|_| ()).ok_or_else(no_account)
    }

    fn with<T>(&self, f: impl FnOnce(&mut Vault) -> R<T>) -> R<T> {
        // not held while the vault works: Tor may be busy with it, and the screen can still close it
        let v = self.held().clone().ok_or_else(closed)?;
        let mut v = lock(&v)?;
        f(&mut v)
    }
}

fn closed() -> Fail {
    Fail::new("closed", "coffre indisponible")
}

/// After a panic the vault may be half changed: it is not used again, the file keeps its last saved state.
fn lock(v: &Mutex<Vault>) -> R<MutexGuard<'_, Vault>> {
    v.lock().map_err(|_| closed())
}

/// Leaves Tor and the vault, and waits a moment for its file to be free: a member may be connected.
fn let_go(net: &mut Option<Arc<hush_net::Net>>, held: &mut Option<Arc<Mutex<Vault>>>) {
    if let Some(n) = net.take() {
        n.stop();
    }
    let Some(v) = held.take() else { return };
    let end = std::time::Instant::now() + std::time::Duration::from_secs(4);
    while Arc::strong_count(&v) > 1 && std::time::Instant::now() < end {
        std::thread::sleep(std::time::Duration::from_millis(10));
    }
}

/// The folder a file is in, with « ~ » for one's own.
fn folder(p: &Path) -> String {
    let dir = p.parent().unwrap_or(p);
    let home = std::env::var_os(if cfg!(windows) { "USERPROFILE" } else { "HOME" }).filter(|h| !h.is_empty());
    match home.and_then(|h| dir.strip_prefix(h).ok().map(Path::to_path_buf)) {
        Some(rest) if rest.as_os_str().is_empty() => "~".into(),
        Some(rest) => Path::new("~").join(rest).to_string_lossy().into(),
        None => dir.to_string_lossy().into(),
    }
}

fn no_account() -> Fail {
    Fail::new("no_account", "pas de compte sur cet appareil")
}

fn write_out(v: &mut Vault, inv: Uuid, item: Uuid, to: &Path) -> R<()> {
    let mut f = std::fs::OpenOptions::new().write(true).create_new(true).open(to)?;
    v.read_file(inv, item, &mut f)?;
    f.sync_all()?;
    drop(f);
    copies::from_elsewhere(to);
    Ok(())
}

/// Only a page of the web is ever handed to the browser. An onion address would be looked up in clear.
pub fn web_address(url: &str) -> R<&str> {
    let lower = url.to_ascii_lowercase();
    let host = lower.strip_prefix("https://").or(lower.strip_prefix("http://")).map(|r| r.split(['/', '?', '#']).next().unwrap_or_default());
    // the address may start with a name and end with a port
    let host = host.map(|h| h.rsplit('@').next().unwrap_or_default().split(':').next().unwrap_or_default().trim_end_matches('.'));
    match host {
        Some(h) if h.contains('.') && !h.ends_with(".onion") && !url.contains(|c: char| c.is_whitespace() || c.is_control() || "\"\\<>^`{|}".contains(c)) => Ok(url),
        _ => Err(Fail::new("no_app", "cette adresse ne s'ouvre pas dans le navigateur")),
    }
}

fn list(v: &mut Vault) -> Value {
    let copies: Vec<Uuid> = v.copies().unwrap_or_default().iter().map(|c| c.investigation).collect();
    let mut projects = Vec::new();
    for i in v.investigations() {
        // one project that cannot be read does not hide the others
        let overview = v.overview(i.uuid).ok();
        projects.push(json!({ "uuid": i.uuid, "title": i.title, "overview": overview, "copy": copies.contains(&i.uuid) }));
    }
    json!({ "name": v.name(), "encrypted": !v.is_plain(), "header": v.header_info(), "path": v.path(), "folder": folder(v.path()), "projects": projects })
}

fn version(id: &str) -> R<Id> {
    id.parse().map_err(|_| Fail::new("invalid", "version illisible"))
}

fn told(x: &VersionInfo) -> Value {
    let mut out = json!(x);
    out["fingerprint"] = json!(x.signer.as_deref().map(fingerprint));
    out
}

fn writable(v: &mut Vault, inv: Uuid) -> R<bool> {
    let m = v.members_view(inv)?;
    Ok(m.open || m.my_role.is_some_and(|r| r >= Role::Writer))
}

/// Without an account yet, nobody knows: the project is offered for changes, and asks for one first.
fn state(v: &mut Vault, inv: Uuid, someone: bool) -> R<Value> {
    let history = v.history(inv)?;
    // how many times each card was changed since it was added
    let mut edits: BTreeMap<String, u32> = BTreeMap::new();
    for a in json!(history.iter().map(|h| &h.actions).collect::<Vec<_>>()).as_array().into_iter().flatten().flat_map(|l| l.as_array().into_iter().flatten()) {
        if let ("edit", Some(u)) = (a["op"].as_str().unwrap_or_default(), a["item"].as_str()) {
            *edits.entry(u.into()).or_default() += 1;
        }
    }
    // the name and the key one has here, which are not those of other projects
    let me = if someone { Some(v.identity_for(inv)?) } else { None };
    let tree = v.investigation(inv)?;
    let mut conflicts = Vec::new();
    for c in &tree.conflicts {
        let (ours, theirs) = v.conflict_items(inv, c.item)?;
        conflicts.push(json!({ "item": c.item, "fields": c.fields, "author": c.theirs_author, "ours": ours, "theirs": theirs }));
    }
    let tags = v.investigations().into_iter().find(|i| i.uuid == inv).map(|i| i.tags);
    Ok(json!({ "tree": tree, "versions": history.len(), "tags": tags, "conflicts": conflicts, "items": v.items(inv)?, "trash": v.trash(inv)?, "head": history.first().map(|h| h.id), "edits": edits, "me": me, "manual": v.manual_status(inv)?,
        "writable": !someone || writable(v, inv)? }))
}

fn step(v: &mut Vault, inv: Uuid, s: Step, added: &mut Vec<Uuid>) -> R<()> {
    match s {
        Step::Add { kind, patch, x, y, from } => {
            let mut n = NewItem::new(kind, patch.title.clone().unwrap_or_default());
            n.entity_type = patch.entity_type.clone();
            n.text = patch.text.clone().flatten();
            n.url = patch.url.clone().flatten();
            n.url_at = patch.url_at;
            n.source = patch.source.clone().flatten();
            n.tags = patch.tags.clone().unwrap_or_default();
            n.fields = clean_fields(patch.fields.unwrap_or_default());
            let u = v.add_item(inv, n)?;
            added.push(u);
            v.move_card(inv, u, x, y)?;
            if let Some(f) = from {
                v.link(inv, f, u, "")?;
            }
        }
        Step::AddFile { path, x, y, folder, aside } => {
            let u = v.add_path(inv, Path::new(&path), folder)?;
            added.push(u);
            if aside {
                // `hidden` too: what the versions before `aside` look at
                put(v, inv, vec![json!({ "id": format!("flags-{u}"), "type": "flags", "x": 0, "y": 0, "w": 0, "h": 0, "item": u, "flags": { "hidden": true, "aside": true } })])?;
            } else if folder.is_none() {
                v.move_card(inv, u, x, y)?;
            }
        }
        Step::Update { item, patch } => v.update_item(inv, item, |i| patch.apply(i))?,
        Step::Photo { item, photo, path } => hush_explore::set_photo(v, inv, item, photo, path.as_deref())?,
        Step::Delete { item } => v.delete_item(inv, item)?,
        Step::Undelete { item } => v.restore_item(inv, item)?,
        Step::Move { item, x, y } => v.move_card(inv, item, x, y)?,
        Step::Link { from, to } if from == to => {}
        Step::Link { from, to } => v.link(inv, from, to, "")?,
        Step::Relabel { from, to, label } => v.relabel_link(inv, from, to, label)?,
        Step::Reverse { from, to } => v.reverse_link(inv, from, to)?,
        Step::Unlink { from, to } => v.unlink(inv, from, to)?,
        Step::Report { title, text, x, y } => {
            let mark = v.investigation(inv)?.board.into_values().find(|m| m["type"] == "report");
            let note = mark.and_then(|m| m["item"].as_str()?.parse::<Uuid>().ok()).filter(|u| v.items(inv).is_ok_and(|l| l.iter().any(|i| i.uuid == *u)));
            if let Some(u) = note {
                return Ok(v.update_item(inv, u, |i| i.text = Some([i.text.take().unwrap_or_default(), text].into_iter().filter(|t| !t.is_empty()).collect::<Vec<_>>().join("\n\n")))?);
            }
            let mut n = NewItem::new(ItemKind::Text, title);
            n.text = Some(text);
            let u = v.add_item(inv, n)?;
            added.push(u);
            v.move_card(inv, u, x, y)?;
            put(v, inv, vec![json!({ "id": "report", "type": "report", "x": 0, "y": 0, "w": 0, "h": 0, "item": u })])?;
        }
        Step::BoardPut { elements } => put(v, inv, elements)?,
        Step::BoardRemove { ids } => v.board_remove(inv, &ids)?,
        Step::Restore { version, from } => {
            let head = v.history(inv)?.first().map(|h| h.id.to_string());
            if from.is_some() && from != head {
                return Err(Fail::new("moved", "un membre vient de modifier ce projet"));
            }
            v.restore(inv, self::version(&version)?)?;
        }
        Step::Tag { name, version } => {
            let (name, id) = (name.trim(), self::version(&version)?);
            if name.is_empty() {
                return Err(Error::Invalid("nom vide".into()).into());
            }
            // only a version of this project
            v.tree_at(inv, id)?;
            v.tag(inv, name, Some(id))?;
        }
        Step::Resolve { item, theirs } => v.resolve_conflict(inv, item, theirs)?,
    }
    Ok(())
}
