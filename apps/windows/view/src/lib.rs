//! What the Windows app reads from a vault. It shows and never writes: nothing here calls `save`,
//! and the account it opens with lives in memory and is forgotten when the vault closes.

use std::path::Path;
use std::sync::Mutex;

use hush_core::{Credentials, Device, Error, HeaderInfo, Unlock, Vault};
use serde::Serialize;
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

/// The vault on screen, one at a time.
#[derive(Default)]
pub struct Session(Mutex<Option<Vault>>);

impl Session {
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
            Some(pw) => {
                let mut c = Credentials::password(pw);
                if let Some(k) = keyfile {
                    c = c.with_keyfile(std::fs::read(k)?);
                }
                Unlock::Credentials(c)
            }
            None => Unlock::None,
        };
        let mut v = Vault::open_on(Path::new(path), unlock, "", Device::memory())?;
        let mut projects = Vec::new();
        for i in v.investigations() {
            // one project that cannot be read does not hide the others
            let overview = v.overview(i.uuid).ok();
            projects.push(json!({ "uuid": i.uuid, "title": i.title, "overview": overview }));
        }
        let out = json!({ "name": v.name(), "encrypted": !v.is_plain(), "projects": projects });
        *held = Some(v);
        Ok(out)
    }

    pub fn project(&self, inv: Uuid) -> R<Value> {
        self.with(|v| Ok(json!({ "tree": v.investigation(inv)?, "items": v.items(inv)? })))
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
        // after a panic the vault may be half read: it is dropped, nothing was going to be written
        self.0.lock().unwrap_or_else(|p| {
            let mut g = p.into_inner();
            *g = None;
            g
        })
    }

    fn with<T>(&self, f: impl FnOnce(&mut Vault) -> R<T>) -> R<T> {
        f(self.held().as_mut().ok_or_else(|| Fail::new("closed", "coffre indisponible"))?)
    }
}
