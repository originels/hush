//! What the Windows app does with a vault: shows its projects, and changes them. Every change is saved
//! at once, signed with this device's account, like on the Mac.

use std::path::Path;
use std::sync::Mutex;

use hush_core::{clean_fields, CreateOptions, Credentials, Error, Field, HeaderInfo, Item, ItemKind, NewItem, Role, Unlock, Vault};
pub use hush_core::{Device, KdfParams, Pick};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use uuid::Uuid;

/// Larger files are not read just to show a small picture.
const PICTURE_MAX: u64 = 40 << 20;

/// An error as the screen receives it: a stable code, and the core's French message to translate.
#[derive(Debug, Serialize)]
pub struct Fail {
    pub code: &'static str,
    pub message: String,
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
    AddFile { path: String, x: f64, y: f64 },
    Update { item: Uuid, patch: Patch },
    /// To the trash.
    Delete { item: Uuid },
    Move { item: Uuid, x: f64, y: f64 },
    Link { from: Uuid, to: Uuid },
    Relabel { from: Uuid, to: Uuid, label: String },
    Reverse { from: Uuid, to: Uuid },
    Unlink { from: Uuid, to: Uuid },
    BoardPut { elements: Vec<Value> },
    BoardRemove { ids: Vec<String> },
    /// Back to an earlier version, as a new one: how undoing works.
    Restore { version: String },
}

/// The vault on screen, one at a time, and the account that signs what is changed.
pub struct Session {
    device: Device,
    vault: Mutex<Option<Vault>>,
}

impl Session {
    pub fn new(device: Device) -> Self {
        Self { device, vault: Mutex::default() }
    }

    /// The account of this device. None: nothing can be changed before one is made.
    pub fn account(&self) -> R<Value> {
        Ok(json!(self.device.account()?))
    }

    pub fn create_account(&self, name: &str) -> R<Value> {
        self.device.create_account(name)?;
        if let Some(v) = self.held().as_mut() {
            v.reload_account()?;
        }
        self.account()
    }

    /// What the file says of itself before any password.
    pub fn info(path: &str) -> R<Value> {
        let p = Path::new(path);
        Ok(json!({
            "path": path,
            "name": p.file_stem().map(|s| s.to_string_lossy()),
            "header": header(p)?,
        }))
    }

    pub fn open(&self, path: &str, password: Option<String>, keyfile: Option<String>) -> R<Value> {
        let mut held = self.held();
        // the file of the vault on screen is let go first: it may be the same one
        *held = None;
        // a share or a backup is not opened like a vault: its projects are added to one
        if header(Path::new(path))?.purpose != "vault" {
            return Err(Fail::new("not_a_vault", "ce fichier n'est pas un coffre"));
        }
        let unlock = match password {
            Some(pw) => Unlock::Credentials(credentials(pw, keyfile)?),
            None => Unlock::None,
        };
        let v = held.insert(Vault::open_on(Path::new(path), unlock, "", self.device.clone())?);
        Ok(list(v))
    }

    /// A new vault, always encrypted, opened at once.
    pub fn create(&self, path: &str, name: &str, password: String, kdf: KdfParams) -> R<Value> {
        let me = self.device.account()?.ok_or_else(no_account)?;
        if password.is_empty() {
            return Err(Error::Invalid("mot de passe vide".into()).into());
        }
        let mut held = self.held();
        *held = None;
        let o = CreateOptions { name: name.into(), credentials: Some(credentials(password, None)?), kdf, author: me.identity.name };
        let v = held.insert(Vault::create_on(Path::new(path), o, self.device.clone())?);
        Ok(list(v))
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

    pub fn project(&self, inv: Uuid) -> R<Value> {
        let someone = self.device.account()?.is_some();
        self.with(|v| state(v, inv, someone))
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
            out["unsaved"] = json!(saved.is_err() || v.is_dirty());
            out["failed"] = json!(done.and(saved).err());
            Ok(out)
        })
    }

    /// Whether something is still only in memory, after a save that failed.
    pub fn unsaved(&self) -> bool {
        self.held().as_ref().is_some_and(|v| v.is_dirty())
    }

    /// The bytes of an image, for its card. Kept in memory only.
    pub fn picture(&self, inv: Uuid, item: Uuid) -> R<Vec<u8>> {
        self.with(|v| {
            let f = v.item(inv, item)?.file.ok_or_else(|| Fail::new("not_found", "cet élément n'a pas de fichier"))?;
            if !f.mime.starts_with("image/") || f.size > PICTURE_MAX {
                return Err(Fail::new("invalid", "pas d'aperçu pour ce fichier"));
            }
            let mut out = Vec::with_capacity(f.size as usize);
            v.read_file(inv, item, &mut out)?;
            Ok(out)
        })
    }

    pub fn close(&self) {
        *self.held() = None;
    }

    fn held(&self) -> std::sync::MutexGuard<'_, Option<Vault>> {
        // after a panic the vault may be half changed: it is dropped, the file keeps its last saved state
        self.vault.lock().unwrap_or_else(|p| {
            let mut g = p.into_inner();
            *g = None;
            g
        })
    }

    fn signed(&self) -> R<()> {
        self.device.account()?.map(|_| ()).ok_or_else(no_account)
    }

    fn with<T>(&self, f: impl FnOnce(&mut Vault) -> R<T>) -> R<T> {
        f(self.held().as_mut().ok_or_else(|| Fail::new("closed", "coffre indisponible"))?)
    }
}

fn no_account() -> Fail {
    Fail::new("no_account", "pas de compte sur cet appareil")
}

fn list(v: &mut Vault) -> Value {
    let mut projects = Vec::new();
    for i in v.investigations() {
        // one project that cannot be read does not hide the others
        let overview = v.overview(i.uuid).ok();
        projects.push(json!({ "uuid": i.uuid, "title": i.title, "overview": overview }));
    }
    json!({ "name": v.name(), "encrypted": !v.is_plain(), "projects": projects })
}

fn writable(v: &mut Vault, inv: Uuid) -> R<bool> {
    let m = v.members_view(inv)?;
    Ok(m.open || m.my_role.is_some_and(|r| r >= Role::Writer))
}

/// Without an account yet, nobody knows: the project is offered for changes, and asks for one first.
fn state(v: &mut Vault, inv: Uuid, someone: bool) -> R<Value> {
    let head = v.history(inv)?.first().map(|h| h.id);
    Ok(json!({ "tree": v.investigation(inv)?, "items": v.items(inv)?, "head": head, "writable": !someone || writable(v, inv)? }))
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
        Step::AddFile { path, x, y } => {
            let u = v.add_path(inv, Path::new(&path), None)?;
            added.push(u);
            v.move_card(inv, u, x, y)?;
        }
        Step::Update { item, patch } => v.update_item(inv, item, |i| patch.apply(i))?,
        Step::Delete { item } => v.delete_item(inv, item)?,
        Step::Move { item, x, y } => v.move_card(inv, item, x, y)?,
        Step::Link { from, to } if from == to => {}
        Step::Link { from, to } => v.link(inv, from, to, "")?,
        Step::Relabel { from, to, label } => v.relabel_link(inv, from, to, label)?,
        Step::Reverse { from, to } => v.reverse_link(inv, from, to)?,
        Step::Unlink { from, to } => v.unlink(inv, from, to)?,
        Step::BoardPut { elements } => v.board_put(inv, elements)?,
        Step::BoardRemove { ids } => v.board_remove(inv, &ids)?,
        Step::Restore { version } => {
            v.restore(inv, version.parse().map_err(|_| Fail::new("invalid", "version illisible"))?)?;
        }
    }
    Ok(())
}
