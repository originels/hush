//! A newer Hush, from the releases of its GitHub repository.
//!
//! Each release has an `update.json` (its version, and the size and SHA-256 of each file) and an `update.json.sig`:
//! the Ed25519 signature of those bytes, by a key that is not on GitHub. The public half is below. A release
//! without that signature is never installed, even if someone took over the repository.
//!
//! The request says nothing of whoever makes it, but GitHub sees the address it comes from.

use std::collections::BTreeMap;
use std::fs::{self, File};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::time::Duration;

use base64::{engine::general_purpose::STANDARD as B64, Engine as _};
use ed25519_dalek::{Signature, VerifyingKey};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

/// The public key of the releases, in base64. Empty: this copy of Hush does not look for updates.
/// Both can be replaced when compiling, to try an update without publishing one.
const KEY: &str = match option_env!("HUSH_UPDATE_KEY") {
    Some(k) => k,
    None => "4/pF6SfeVwTm3I+wiU68MDr0BT4MVLQqJ+fdAL53TiY=",
};
const FROM: &str = match option_env!("HUSH_UPDATE_FROM") {
    Some(u) => u,
    None => "https://github.com/originels/hush/releases/latest/download/",
};

/// What a release says of itself.
#[derive(Serialize, Deserialize)]
pub struct Release {
    pub version: String,
    pub files: BTreeMap<String, Entry>,
}

#[derive(Serialize, Deserialize, Clone)]
pub struct Entry {
    pub size: u64,
    pub sha256: String,
}

/// A newer Hush, for this system.
#[derive(Serialize, Deserialize, Clone)]
pub struct Found {
    pub version: String,
    pub file: String,
    #[serde(flatten)]
    pub entry: Entry,
}

#[derive(Debug, PartialEq)]
pub enum Fault {
    /// GitHub does not answer.
    Unreachable,
    /// What arrived is not what was signed.
    NotOurs,
    /// It cannot be written here.
    Disk,
}

impl Fault {
    pub fn code(&self) -> &'static str {
        match self {
            Fault::Unreachable => "unreachable",
            Fault::NotOurs => "not_ours",
            Fault::Disk => "disk",
        }
    }
}

/// « 0.10.2 » as numbers. Anything else is not a version of Hush.
fn numbers(v: &str) -> Option<[u32; 3]> {
    let mut p = v.split('.').map(|n| if n.bytes().all(|b| b.is_ascii_digit()) { n.parse().ok() } else { None });
    let r = [p.next()??, p.next()??, p.next()??];
    p.next().is_none().then_some(r)
}

/// Checks the signature, then whether it is newer than `current` and has `file`.
fn newer(json: &[u8], signature: &str, key: &str, current: &str, file: &str) -> Result<Option<Found>, Fault> {
    let bad = |_| Fault::NotOurs;
    let key: [u8; 32] = B64.decode(key).map_err(bad)?.try_into().map_err(|_| Fault::NotOurs)?;
    let signature = Signature::from_slice(&B64.decode(signature.trim()).map_err(bad)?).map_err(|_| Fault::NotOurs)?;
    let key = VerifyingKey::from_bytes(&key).map_err(|_| Fault::NotOurs)?;
    key.verify_strict(json, &signature).map_err(|_| Fault::NotOurs)?;
    let r: Release = serde_json::from_slice(json).map_err(|_| Fault::NotOurs)?;
    // an older one, though signed, is never put back
    if numbers(&r.version).ok_or(Fault::NotOurs)? <= numbers(current).ok_or(Fault::NotOurs)? {
        return Ok(None);
    }
    Ok(r.files.get(file).map(|e| Found { version: r.version.clone(), file: file.into(), entry: e.clone() }))
}

fn agent(whole: Duration) -> ureq::Agent {
    ureq::Agent::config_builder()
        // to try an update from this computer
        .https_only(FROM.starts_with("https://"))
        .timeout_connect(Some(Duration::from_secs(20)))
        .timeout_global(Some(whole))
        .user_agent("Hush")
        .build()
        .into()
}

/// Whether this copy can look for updates.
pub fn ready() -> bool {
    !KEY.is_empty()
}

/// The newer Hush, if there is one with `file`.
pub fn look(current: &str, file: &str) -> Result<Option<Found>, Fault> {
    if !ready() {
        return Ok(None);
    }
    let a = agent(Duration::from_secs(60));
    let get = |name: &str| -> Result<Option<Vec<u8>>, Fault> {
        match a.get(format!("{FROM}{name}")).call() {
            Ok(mut r) => r.body_mut().with_config().limit(64 << 10).read_to_vec().map(Some).map_err(|_| Fault::Unreachable),
            // a release from before the updates
            Err(ureq::Error::StatusCode(404)) => Ok(None),
            Err(_) => Err(Fault::Unreachable),
        }
    };
    let (Some(json), Some(sig)) = (get("update.json")?, get("update.json.sig")?) else { return Ok(None) };
    newer(&json, &String::from_utf8_lossy(&sig), KEY, current, file)
}

/// Copies what `from` gives to `to`, only if it is what was signed. `on`: how much arrived.
fn keep(from: &mut dyn Read, to: &Path, e: &Entry, on: &mut dyn FnMut(u64)) -> Result<(), Fault> {
    let mut f = File::create(to).map_err(|_| Fault::Disk)?;
    let (mut sum, mut n, mut buf) = (Sha256::new(), 0u64, vec![0u8; 64 << 10]);
    loop {
        let k = from.read(&mut buf).map_err(|_| Fault::Unreachable)?;
        if k == 0 {
            break;
        }
        n += k as u64;
        if n > e.size {
            return Err(Fault::NotOurs);
        }
        sum.update(&buf[..k]);
        f.write_all(&buf[..k]).map_err(|_| Fault::Disk)?;
        on(n);
    }
    // cut short on the way
    if n < e.size {
        return Err(Fault::Unreachable);
    }
    if !hex(&sum.finalize()).eq_ignore_ascii_case(&e.sha256) {
        return Err(Fault::NotOurs);
    }
    f.sync_all().map_err(|_| Fault::Disk)
}

fn hex(b: &[u8]) -> String {
    b.iter().map(|b| format!("{b:02x}")).collect()
}

/// Whether the file is still the one that was signed: to be asked again just before it is used.
pub fn intact(path: &Path, e: &Entry) -> bool {
    let sum = || -> std::io::Result<String> {
        let (mut f, mut sum, mut buf) = (File::open(path)?, Sha256::new(), vec![0u8; 64 << 10]);
        loop {
            match f.read(&mut buf)? {
                0 => return Ok(hex(&sum.finalize())),
                k => sum.update(&buf[..k]),
            }
        }
    };
    sum().is_ok_and(|s| s.eq_ignore_ascii_case(&e.sha256))
}

/// Downloads it into `dir`, which is for updates only: the ones of before are removed.
pub fn fetch(found: &Found, dir: &Path, mut on: impl FnMut(u64)) -> Result<PathBuf, Fault> {
    // the name is one of ours, never a path
    if found.file.contains(['/', '\\']) || numbers(&found.version).is_none() {
        return Err(Fault::NotOurs);
    }
    let here = dir.join(&found.version);
    let (done, part) = (here.join(&found.file), here.join("part"));
    if intact(&done, &found.entry) {
        return Ok(done);
    }
    let _ = fs::remove_dir_all(dir);
    fs::create_dir_all(&here).map_err(|_| Fault::Disk)?;
    let mut r = agent(Duration::from_secs(3600)).get(format!("{FROM}{}", found.file)).call().map_err(|_| Fault::Unreachable)?;
    let kept = keep(&mut r.body_mut().as_reader(), &part, &found.entry, &mut on).and_then(|()| fs::rename(&part, &done).map_err(|_| Fault::Disk));
    if let Err(e) = kept {
        let _ = fs::remove_dir_all(&here);
        return Err(e);
    }
    Ok(done)
}

/// Writes `update.json` and its signature for the files of a release. Only used to publish one.
pub fn sign(secret: &[u8; 32], version: &str, files: &[PathBuf]) -> std::io::Result<(String, String)> {
    use ed25519_dalek::{Signer, SigningKey};
    let mut l = BTreeMap::new();
    for p in files {
        let b = fs::read(p)?;
        let name = p.file_name().unwrap_or_default().to_string_lossy().into_owned();
        l.insert(name, Entry { size: b.len() as u64, sha256: hex(&Sha256::digest(&b)) });
    }
    let json = serde_json::to_string_pretty(&Release { version: version.into(), files: l })? + "\n";
    let s = SigningKey::from_bytes(secret).sign(json.as_bytes());
    Ok((json, B64.encode(s.to_bytes()) + "\n"))
}

/// The public half of a secret key, as written in `KEY`.
pub fn public(secret: &[u8; 32]) -> String {
    B64.encode(ed25519_dalek::SigningKey::from_bytes(secret).verifying_key().to_bytes())
}

#[cfg(test)]
mod tests {
    use super::*;

    const SECRET: [u8; 32] = [7; 32];

    fn release(dir: &Path, version: &str) -> (String, String) {
        let f = dir.join("Hush.zip");
        fs::write(&f, b"the app").unwrap();
        sign(&SECRET, version, &[f]).unwrap()
    }

    #[test]
    fn versions_are_numbers() {
        assert!(numbers("0.10.0") > numbers("0.9.9"));
        for bad in ["", "1.2", "1.2.3.4", "1.2.x", "v1.2.3", "1.2.+3", "1..3"] {
            assert_eq!(numbers(bad), None, "{bad}");
        }
    }

    #[test]
    fn only_a_newer_one_signed_by_us() {
        let d = tempfile::tempdir().unwrap();
        let (json, sig) = release(d.path(), "0.10.0");
        let key = public(&SECRET);
        let at = |json: &str, sig: &str, key: &str, now| newer(json.as_bytes(), sig, key, now, "Hush.zip").map(|f| f.map(|f| f.version));
        assert_eq!(at(&json, &sig, &key, "0.9.0"), Ok(Some("0.10.0".into())));
        assert_eq!(at(&json, &sig, &key, "0.10.0"), Ok(None));
        assert_eq!(at(&json, &sig, &key, "0.11.0"), Ok(None));
        // another key, another text, no signature
        assert_eq!(at(&json, &sig, &public(&[8; 32]), "0.9.0"), Err(Fault::NotOurs));
        assert_eq!(at(&json.replace("0.10.0", "0.99.0"), &sig, &key, "0.9.0"), Err(Fault::NotOurs));
        assert_eq!(at(&json, "", &key, "0.9.0"), Err(Fault::NotOurs));
        // nothing for this system
        assert!(newer(json.as_bytes(), &sig, &key, "0.9.0", "Hush.rpm").unwrap().is_none());
    }

    #[test]
    fn only_the_file_that_was_signed_is_kept() {
        let d = tempfile::tempdir().unwrap();
        let (json, sig) = release(d.path(), "0.10.0");
        let e = newer(json.as_bytes(), &sig, &public(&SECRET), "0.9.0", "Hush.zip").unwrap().unwrap().entry;
        let to = d.path().join("part");
        let mut seen = 0;
        assert_eq!(keep(&mut &b"the app"[..], &to, &e, &mut |n| seen = n), Ok(()));
        assert_eq!(seen, 7);
        assert!(intact(&to, &e));
        assert_eq!(keep(&mut &b"the apq"[..], &to, &e, &mut |_| ()), Err(Fault::NotOurs));
        assert!(!intact(&to, &e));
        assert_eq!(keep(&mut &b"the app, and more"[..], &to, &e, &mut |_| ()), Err(Fault::NotOurs));
        assert_eq!(keep(&mut &b"the"[..], &to, &e, &mut |_| ()), Err(Fault::Unreachable));
    }
}
