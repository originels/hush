//! C ABI over hush-core for the macOS app.
//!
//! An opaque handle per open vault, JSON across the boundary, one `hush_call` for every operation.
//! Every function catches panics; on failure it returns NULL / false and `hush_last_error()` gives
//! `{"code": "...", "message": "..."}`. Every returned string is freed with `hush_string_free`.

use std::cell::RefCell;
use std::ffi::{c_char, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::path::Path;
use std::sync::{Arc, Mutex};

use base64::Engine as _;
use hush_core::*;
use serde_json::{json, Value};
use uuid::Uuid;

/// An open vault, and Tor while sync is on. Calls may come from several threads: the network
/// ones (join, sync) block for a while and the app runs them in the background.
pub struct HushVault {
    vault: Arc<Mutex<Vault>>,
    net: Mutex<Option<Arc<hush_net::Net>>>,
    /// The way to look at sites through Tor, while one is.
    web: Mutex<Option<Arc<hush_net::Passage>>>,
    explorer: hush_explore::Explorer,
}

impl HushVault {
    fn new(vault: Vault) -> *mut HushVault {
        // Tor is not started here: the app starts it ("tor_resume" or "set_sync") once it knows
        // the Mac is on Wi-Fi, and pauses it when the network goes away.
        let hv = HushVault { vault: Arc::new(Mutex::new(vault)), net: Mutex::new(None), web: Mutex::new(None), explorer: Default::default() };
        Box::into_raw(Box::new(hv))
    }

    fn lock(&self) -> R<std::sync::MutexGuard<'_, Vault>> {
        self.vault.lock().map_err(|_| invalid("coffre indisponible"))
    }
}

fn net_fail(m: String) -> Fail {
    Fail { code: "network".into(), message: m }
}

struct Fail {
    code: String,
    message: String,
}

impl From<Error> for Fail {
    fn from(e: Error) -> Self {
        Fail { code: e.code().into(), message: e.to_string() }
    }
}

impl From<hush_explore::Fault> for Fail {
    fn from(f: hush_explore::Fault) -> Self {
        Fail { code: f.code().into(), message: f.message() }
    }
}

impl From<serde_json::Error> for Fail {
    fn from(e: serde_json::Error) -> Self {
        Fail { code: "json".into(), message: e.to_string() }
    }
}

impl From<std::io::Error> for Fail {
    fn from(e: std::io::Error) -> Self {
        Fail { code: "io".into(), message: e.to_string() }
    }
}

fn invalid(m: impl Into<String>) -> Fail {
    Fail { code: "invalid".into(), message: m.into() }
}

type R<T> = std::result::Result<T, Fail>;

thread_local! {
    static LAST_ERROR: RefCell<Option<String>> = const { RefCell::new(None) };
}

fn guard<T>(fallback: T, f: impl FnOnce() -> R<T>) -> T {
    LAST_ERROR.with(|e| *e.borrow_mut() = None);
    let fail = match catch_unwind(AssertUnwindSafe(f)) {
        Ok(Ok(v)) => return v,
        Ok(Err(fail)) => fail,
        Err(_) => Fail { code: "panic".into(), message: "erreur interne".into() },
    };
    let s = json!({ "code": fail.code, "message": fail.message }).to_string();
    LAST_ERROR.with(|e| *e.borrow_mut() = Some(s));
    fallback
}

fn text(p: *const c_char) -> R<Option<String>> {
    if p.is_null() {
        return Ok(None);
    }
    let s = unsafe { CStr::from_ptr(p) }.to_str().map_err(|_| invalid("texte non UTF-8"))?;
    Ok(Some(s.to_string()))
}

fn need(p: *const c_char, what: &str) -> R<String> {
    text(p)?.ok_or_else(|| invalid(format!("{what} manquant")))
}

fn out(s: String) -> *mut c_char {
    CString::new(s).map(CString::into_raw).unwrap_or(std::ptr::null_mut())
}

fn credentials(password: Option<String>, keyfile: Option<String>) -> R<Option<Credentials>> {
    let Some(pw) = password else { return Ok(None) };
    let mut c = Credentials::password(pw);
    if let Some(k) = keyfile {
        c = c.with_keyfile(std::fs::read(k)?);
    }
    Ok(Some(c))
}

#[no_mangle]
pub extern "C" fn hush_version() -> *mut c_char {
    out(hush_core::VERSION.to_string())
}

#[no_mangle]
pub extern "C" fn hush_last_error() -> *mut c_char {
    LAST_ERROR.with(|e| e.borrow().clone()).map(out).unwrap_or(std::ptr::null_mut())
}

/// # Safety
/// `s` must come from this library, and be freed once.
#[no_mangle]
pub unsafe extern "C" fn hush_string_free(s: *mut c_char) {
    if !s.is_null() {
        drop(unsafe { CString::from_raw(s) });
    }
}

/// A newer Hush: `{"op": "look", "version", "file"}` gives it or null, `{"op": "fetch", "found", "dir"}` the path of the
/// checked file. `on`: how much of it arrived. Waits on the network.
#[no_mangle]
pub extern "C" fn hush_update(request: *const c_char, on: Option<extern "C" fn(u64)>) -> *mut c_char {
    let fault = |f: hush_update::Fault| Fail { code: f.code().into(), message: "mise à jour impossible".into() };
    guard(std::ptr::null_mut(), || {
        let q: Value = serde_json::from_str(&need(request, "demande")?)?;
        let said = |k: &str| q[k].as_str().ok_or_else(|| invalid(format!("{k} manquant")));
        let r = match said("op")? {
            "ready" => json!(hush_update::ready()),
            "look" => json!(hush_update::look(said("version")?, said("file")?).map_err(fault)?),
            "fetch" => {
                let found: hush_update::Found = serde_json::from_value(q["found"].clone())?;
                json!(hush_update::fetch(&found, Path::new(said("dir")?), |n| if let Some(f) = on { f(n) }).map_err(fault)?)
            }
            _ => return Err(invalid("opération inconnue")),
        };
        Ok(out(r.to_string()))
    })
}

/// The streets of the page of places: see `hush_streets::answer`. Waits on the network.
#[no_mangle]
pub extern "C" fn hush_streets(request: *const c_char) -> *mut c_char {
    guard(std::ptr::null_mut(), || {
        let q: Value = serde_json::from_str(&need(request, "demande")?)?;
        let r = hush_streets::answer(&q, hush_core::fold).map_err(|f| Fail { code: f.code().into(), message: "rues indisponibles".into() })?;
        Ok(out(r.to_string()))
    })
}

/// What a card can show on a map: see `hush_core::sights` and `hush_ip`. Nothing is asked of the network.
///
/// `{"op": "sights", "lang", "cards"}`, `{"op": "area", "kind", …}`, `{"op": "atlas", "lang"}`, `{"op": "cities", "lang", "lat", "lon"}`, `{"op": "ip", "file", "ips"}`.
#[no_mangle]
pub extern "C" fn hush_map(request: *const c_char) -> *mut c_char {
    guard(std::ptr::null_mut(), || {
        let q: Value = serde_json::from_str(&need(request, "demande")?)?;
        let r = match q["op"].as_str() {
            Some("sights") => {
                let cards: Vec<hush_core::Card> = serde_json::from_value(q["cards"].clone())?;
                json!(hush_core::sights(&cards, q["lang"].as_str().unwrap_or("en")))
            }
            Some("atlas") => json!(hush_core::atlas(q["lang"].as_str().unwrap_or("en"))),
            Some("cities") => {
                let pair = |k: &str| -> R<(f64, f64)> { Ok(serde_json::from_value(q[k].clone())?) };
                json!(hush_core::cities_in(q["lang"].as_str().unwrap_or("en"), pair("lat")?, pair("lon")?, 60))
            }
            Some("area") => json!(hush_core::area(&serde_json::from_value(q.clone())?)),
            Some("ip") => {
                let ips: Vec<String> = serde_json::from_value(q["ips"].clone())?;
                let mut book = q["file"].as_str().and_then(|f| hush_ip::Book::open(Path::new(f)).ok());
                let month = book.as_ref().map(|b| format!("{:04}-{:02}", b.year, b.month));
                let all: Vec<Value> = ips.iter().map(|text| match hush_ip::parse(text) {
                    None => Value::Null,
                    Some(ip) => json!({ "kind": hush_ip::kind(ip), "found": book.as_mut().and_then(|b| b.look(ip).ok()) }),
                }).collect();
                json!({ "month": month, "ips": all })
            }
            _ => return Err(invalid("opération inconnue")),
        };
        Ok(out(r.to_string()))
    })
}

/// What the header says, without a password.
#[no_mangle]
pub extern "C" fn hush_info(path: *const c_char) -> *mut c_char {
    guard(std::ptr::null_mut(), || {
        let p = need(path, "chemin")?;
        Ok(out(serde_json::to_string(&info(Path::new(&p))?)?))
    })
}

#[no_mangle]
pub extern "C" fn hush_strength(password: *const c_char) -> *mut c_char {
    guard(std::ptr::null_mut(), || {
        let pw = text(password)?.unwrap_or_default();
        Ok(out(serde_json::to_string(&strength::estimate(&pw))?))
    })
}

/// The account of this device: it is not in any vault. A JSON request, like `hush_call`.
#[no_mangle]
pub extern "C" fn hush_account(request: *const c_char) -> *mut c_char {
    guard(std::ptr::null_mut(), || {
        let r: Value = serde_json::from_str(&need(request, "requête")?)?;
        Ok(out(account_op(&Device::standard()?, &r)?.to_string()))
    })
}

fn account_op(d: &Device, r: &Value) -> R<Value> {
    let b64 = base64::engine::general_purpose::STANDARD;
    match s(r, "op")? {
        "state" => {}
        "create" => d.create_account(s(r, "name")?)?,
        "restore" => d.restore_account(s(r, "key")?, os(r, "backup").as_ref().map(Path::new), os(r, "name").as_deref().unwrap_or(""))?,
        "note_key" => d.note_account_key()?,
        "set_name" => d.set_name(s(r, "name")?)?,
        "set_photo" => {
            let bytes = os(r, "data").map(|x| b64.decode(x)).transpose().map_err(|_| Error::Invalid("photo illisible".into()))?;
            d.set_photo(bytes.as_deref())?;
        }
        "share_photo" => d.set_photo_shared(r.get("on").and_then(Value::as_bool).unwrap_or(true))?,
        "save_backup" => d.save_backup(Path::new(s(r, "path")?))?,
        "key" => return Ok(json!({ "key": d.account_key()?.as_str() })),
        "photo" => return Ok(json!({ "data": d.photo()?.map(|p| b64.encode(p)) })),
        op => return Err(Error::Invalid(format!("opération inconnue : {op}")).into()),
    }
    Ok(json!({ "account": d.account()?, "converting": d.converting() }))
}

/// Creates a vault. `password` NULL = unencrypted. `fast_kdf` is for tests only.
#[no_mangle]
pub extern "C" fn hush_create(
    path: *const c_char,
    name: *const c_char,
    password: *const c_char,
    keyfile_path: *const c_char,
    author: *const c_char,
    paranoid: bool,
    fast_kdf: bool,
) -> *mut HushVault {
    guard(std::ptr::null_mut(), || {
        let p = need(path, "chemin")?;
        let kdf = if fast_kdf {
            KdfParams::insecure_fast()
        } else if paranoid {
            KdfParams::paranoid()
        } else {
            KdfParams::default()
        };
        let vault = Vault::create_on(
            Path::new(&p),
            CreateOptions {
                name: text(name)?.unwrap_or_else(|| "Mes projets".into()),
                credentials: credentials(text(password)?, text(keyfile_path)?)?,
                kdf,
                author: text(author)?.unwrap_or_else(|| "moi".into()),
            },
            Device::standard()?,
        )?;
        Ok(HushVault::new(vault))
    })
}

/// Opens a vault. `password` NULL for an unencrypted one.
#[no_mangle]
pub extern "C" fn hush_open(
    path: *const c_char,
    password: *const c_char,
    keyfile_path: *const c_char,
    author: *const c_char,
) -> *mut HushVault {
    guard(std::ptr::null_mut(), || {
        let p = need(path, "chemin")?;
        let unlock = match credentials(text(password)?, text(keyfile_path)?)? {
            Some(c) => Unlock::Credentials(c),
            None => Unlock::None,
        };
        let vault = Vault::open_on(Path::new(&p), unlock, text(author)?.unwrap_or_else(|| "moi".into()), Device::standard()?)?;
        Ok(HushVault::new(vault))
    })
}

/// Opens with pieces of the recovery code (a JSON array of strings).
#[no_mangle]
pub extern "C" fn hush_open_recovery(path: *const c_char, pieces_json: *const c_char, author: *const c_char) -> *mut HushVault {
    guard(std::ptr::null_mut(), || {
        let p = need(path, "chemin")?;
        let pieces: Vec<String> = serde_json::from_str(&need(pieces_json, "morceaux")?)?;
        let vault = Vault::open_on(Path::new(&p), Unlock::Recovery(pieces), text(author)?.unwrap_or_else(|| "moi".into()), Device::standard()?)?;
        Ok(HushVault::new(vault))
    })
}

/// Saves and closes. The handle is invalid afterwards, even on failure.
///
/// # Safety
/// `h` must come from `hush_create` / `hush_open`, and be closed once.
#[no_mangle]
pub unsafe extern "C" fn hush_close(h: *mut HushVault) -> bool {
    if h.is_null() {
        return true;
    }
    let b = unsafe { Box::from_raw(h) };
    guard(false, move || {
        b.web.lock().unwrap().take();
        b.explorer.close();
        b.net.lock().unwrap().take();
        b.lock()?.save()?;
        Ok(true)
    })
}

/// Runs one operation: `{"op": "...", ...}` → JSON result, or NULL (see `hush_last_error`).
///
/// # Safety
/// `h` must be a live handle. Calls may overlap; `hush_close` must come after the last one.
#[no_mangle]
pub unsafe extern "C" fn hush_call(h: *mut HushVault, request: *const c_char) -> *mut c_char {
    guard(std::ptr::null_mut(), || {
        let hv = unsafe { h.as_ref() }.ok_or_else(|| invalid("coffre fermé"))?;
        let req: Value = serde_json::from_str(&need(request, "requête")?)?;
        let result = match network(hv, &req)? {
            Some(v) => v,
            None => dispatch(&mut *hv.lock()?, &req)?,
        };
        Ok(out(result.to_string()))
    })
}

/// Tor operations. They hold the vault only for short moments, never while waiting on the network.
fn network(hv: &HushVault, r: &Value) -> R<Option<Value>> {
    let status = |net: &Option<Arc<hush_net::Net>>| -> Value {
        match net {
            Some(n) => serde_json::to_value(n.status()).unwrap_or(Value::Null),
            None => json!({ "state": "off" }),
        }
    };
    Ok(Some(match s(r, "op")? {
        "sync_info" => {
            let info = hv.lock()?.sync_info();
            let net = hv.net.lock().unwrap();
            let events = net.as_ref().map(|n| n.take_events()).unwrap_or_default();
            let routes = net.as_ref().map(|n| n.routes()).unwrap_or_default();
            let latency = net.as_ref().and_then(|n| n.latency_ms());
            json!({ "enabled": info.enabled, "chosen": info.chosen, "address": info.address, "tor": status(&net), "events": events, "routes": routes, "latency": latency })
        }
        "set_sync" => {
            let on = r.get("on").and_then(Value::as_bool).unwrap_or(false);
            hv.lock()?.set_sync_enabled(on)?;
            let mut net = hv.net.lock().unwrap();
            *net = None;
            if on {
                *net = Some(Arc::new(hush_net::Net::start(hv.vault.clone()).map_err(net_fail)?));
            }
            json!({ "enabled": on, "tor": status(&net) })
        }
        // leaves Tor without changing the setting: no network for now
        "tor_pause" => {
            hv.net.lock().unwrap().take();
            json!({ "tor": { "state": "off" } })
        }
        // the door by which a site is seen through Tor: { port, password, tor }. Opened when needed, by the vault's Tor when it is on
        "web_open" => {
            let mut web = hv.web.lock().unwrap();
            if web.as_ref().is_none_or(|w| w.is_lost()) {
                *web = None;
                let net = hv.net.lock().unwrap().clone().filter(|n| !matches!(n.status(), hush_net::Status::Failed { .. }));
                *web = Some(Arc::new(hush_net::Passage::open(net.as_deref()).map_err(net_fail)?));
            }
            let w = web.as_ref().unwrap();
            json!({ "port": w.port(), "password": w.password(), "tor": w.state() })
        }
        // the services someone connected, and what they answer: { ask } (see `hush_explore::Explorer::answer`). Waits on the network
        "explore" => {
            let net = hv.net.lock().unwrap().clone();
            hv.explorer.answer(&hv.vault, net, &r["ask"])?
        }
        "web_close" => {
            hv.web.lock().unwrap().take();
            Value::Null
        }
        // the path a view of a site takes: { name, host } → { way: { host, hops, reached, trip } or null }. Times it now
        "web_way" => {
            let (name, host) = (s(r, "name")?, s(r, "host")?);
            let w = hv.web.lock().unwrap().clone().ok_or_else(|| net_fail("Tor n'est pas prêt".into()))?;
            json!({ "way": w.way(name, host) })
        }
        // whether an address is a relay of Tor, and the names it goes by: { ip } → { relay, names }. Waits on Tor
        "web_ip" => {
            let ip = s(r, "ip")?.parse().map_err(|_| invalid("adresse"))?;
            let w = hv.web.lock().unwrap().clone().ok_or_else(|| net_fail("Tor n'est pas prêt".into()))?;
            let names = w.names(ip).unwrap_or_default();
            json!({ "relay": w.is_relay(ip), "names": names })
        }
        // back on Tor if sync is on and Tor is not running (or gave up)
        "tor_resume" => {
            let on = hv.lock()?.sync_info().enabled;
            let mut net = hv.net.lock().unwrap();
            let failed = net.as_ref().is_some_and(|n| matches!(n.status(), hush_net::Status::Failed { .. }));
            if on && (net.is_none() || failed) {
                *net = None;
                *net = Some(Arc::new(hush_net::Net::start(hv.vault.clone()).map_err(net_fail)?));
            }
            json!({ "tor": status(&net) })
        }
        "invite" => {
            let inv = u(r, "inv")?;
            wait_online(hv)?;
            let code = hv.lock()?.invite(inv)?;
            // the link names the investigation's own address: open it now
            with_net(hv, |n| n.refresh())?;
            json!({ "code": code })
        }
        "join" => {
            let code = s(r, "code")?.to_string();
            hush_core::parse_invite(&code)?;
            if !hv.lock()?.sync_info().enabled {
                hv.lock()?.set_sync_enabled(true)?;
                *hv.net.lock().unwrap() = Some(Arc::new(hush_net::Net::start(hv.vault.clone()).map_err(net_fail)?));
            }
            // a link with a waiting room answers « waiting »: try again once let in
            match with_net(hv, |n| n.join_with(&code, os(r, "password")))? {
                hush_net::Joined::In { received } => serde_json::to_value(received)?,
                hush_net::Joined::Waiting { message } => return Err(Fail { code: "waiting".into(), message }),
            }
        }
        "sync" => {
            let inv = u(r, "inv")?;
            serde_json::to_value(with_net(hv, |n| n.sync(inv))?)?
        }
        // a link with its settings: { inv, name?, role?, password?, max_uses?, days?, waiting_room? }
        "create_link" => {
            let inv = u(r, "inv")?;
            let o: LinkOptions = serde_json::from_value(r.clone())?;
            let id = hv.lock()?.create_link(inv, o)?;
            // the link names the investigation's own address: open it if Tor is there
            if let Some(n) = hv.net.lock().unwrap().clone() {
                n.refresh().map_err(net_fail)?;
            }
            let links = hv.lock()?.links(inv);
            json!({ "id": id, "link": links.into_iter().find(|l| l.id == id) })
        }
        _ => return Ok(None),
    }))
}

/// Runs a blocking network call without holding any lock while it waits.
fn with_net<T>(hv: &HushVault, f: impl FnOnce(&hush_net::Net) -> std::result::Result<T, String>) -> R<T> {
    let n = hv.net.lock().unwrap().clone().ok_or_else(|| net_fail("active la synchronisation par Tor".into()))?;
    f(&n).map_err(net_fail)
}

fn wait_online(hv: &HushVault) -> R<()> {
    with_net(hv, |n| n.wait_online(std::time::Duration::from_secs(120)).map(|_| ()))
}

fn s<'a>(v: &'a Value, k: &str) -> R<&'a str> {
    v.get(k).and_then(Value::as_str).ok_or_else(|| invalid(format!("« {k} » manquant")))
}

/// The free details sent by the app: [{"name": …, "value": …}], cleaned.
fn fields(v: &Value) -> R<Option<Vec<Field>>> {
    match v.get("fields") {
        None | Some(Value::Null) => Ok(None),
        Some(f) => {
            let list: Vec<Field> = serde_json::from_value(f.clone()).map_err(|_| invalid("« fields » illisible"))?;
            Ok(Some(clean_fields(list)))
        }
    }
}

fn os(v: &Value, k: &str) -> Option<String> {
    v.get(k).and_then(Value::as_str).map(str::to_string)
}

fn u(v: &Value, k: &str) -> R<Uuid> {
    Uuid::parse_str(s(v, k)?).map_err(|_| invalid(format!("« {k} » n'est pas un uuid")))
}

fn ou(v: &Value, k: &str) -> R<Option<Uuid>> {
    match v.get(k).and_then(Value::as_str) {
        None | Some("") => Ok(None),
        Some(x) => Uuid::parse_str(x).map(Some).map_err(|_| invalid(format!("« {k} » n'est pas un uuid"))),
    }
}

/// « reader », « writer », « admin » or « owner ».
fn role(v: &Value) -> R<Role> {
    serde_json::from_value(Value::String(s(v, "role")?.to_string()))
        .map_err(|_| invalid("« role » vaut reader, writer, admin ou owner"))
}

fn id(v: &Value, k: &str) -> R<Id> {
    s(v, k)?.parse().map_err(invalid)
}

fn dispatch(v: &mut Vault, r: &Value) -> R<Value> {
    let op = s(r, "op")?;
    Ok(match op {
        "vault" => json!({
            "name": v.name(),
            "path": v.path(),
            "encrypted": !v.is_plain(),
            "header": v.header_info(),
            "settings": v.settings(),
            "dirty": v.is_dirty(),
        }),
        "save" => {
            v.save()?;
            json!(true)
        }
        "rename" => {
            v.rename(s(r, "name")?);
            json!(true)
        }
        "list" => serde_json::to_value(v.investigations())?,
        "overview" => serde_json::to_value(v.overview(u(r, "inv")?)?)?,
        "create_investigation" => json!(v.create_investigation(s(r, "title")?)?),
        "investigation" => {
            let inv = u(r, "inv")?;
            let mut conflicts = Vec::new();
            for c in v.investigation(inv)?.conflicts {
                let (ours, theirs) = v.conflict_items(inv, c.item)?;
                conflicts.push(json!({
                    "item": c.item, "fields": c.fields, "theirs_author": c.theirs_author,
                    "ours": ours, "theirs": theirs,
                }));
            }
            json!({
                "conflicts": conflicts,
                "tree": v.investigation(inv)?,
                "items": v.items(inv)?,
                "trash": v.trash(inv)?,
                "tags": v.investigations().into_iter().find(|i| i.uuid == inv).map(|i| i.tags).unwrap_or_default(),
            })
        }
        // cards that already have one of these values: { inv, values: [{ value, sure }], except }
        "same" => {
            let looked: Vec<hush_core::Looked> = serde_json::from_value(r.get("values").cloned().unwrap_or_default())?;
            serde_json::to_value(v.same(u(r, "inv")?, &looked, ou(r, "except")?)?)?
        }
        // the dates of a project, the oldest first: { inv, month_first, other_calendar }
        "timeline" => {
            let how: hush_core::Reading = serde_json::from_value(r.clone())?;
            serde_json::to_value(v.timeline(u(r, "inv")?, how)?)?
        }
        // details being written: { dates: [{ name, value }], month_first, other_calendar }
        "read_dates" => {
            let how: hush_core::Reading = serde_json::from_value(r.clone())?;
            let dates: Vec<hush_core::Field> = serde_json::from_value(r.get("dates").cloned().unwrap_or_default())?;
            json!(dates.iter().map(|d| hush_core::read_date(&d.name, &d.value, how)).collect::<Vec<_>>())
        }
        // where the cards of a project are, then what was not understood: { inv, lang }
        "places" => serde_json::to_value(v.places(u(r, "inv")?, &os(r, "lang").unwrap_or_default())?)?,
        // what is drawn under them: { lang }, then the names of the cities in sight: { lang, lat: [south, north], lon: [west, east], most }
        "atlas" => serde_json::to_value(hush_core::atlas(&os(r, "lang").unwrap_or_default()))?,
        "cities_in" => {
            let two = |k: &str| -> R<(f64, f64)> { Ok(serde_json::from_value(r.get(k).cloned().unwrap_or_default())?) };
            let most = r.get("most").and_then(Value::as_u64).unwrap_or(100) as usize;
            serde_json::to_value(hush_core::cities_in(&os(r, "lang").unwrap_or_default(), two("lat")?, two("lon")?, most))?
        }
        "set_investigation" => {
            let status = match os(r, "status").as_deref() {
                None => None,
                Some("open") => Some(Status::Open),
                Some("paused") => Some(Status::Paused),
                Some("closed") => Some(Status::Closed),
                Some(x) => return Err(invalid(format!("statut inconnu : {x}"))),
            };
            v.set_investigation(u(r, "inv")?, os(r, "title"), status, os(r, "summary"), None)?;
            json!(true)
        }
        "delete_investigation" => {
            v.delete_investigation(u(r, "inv")?)?;
            json!(true)
        }
        "add_item" => {
            let inv = u(r, "inv")?;
            let kind: ItemKind = serde_json::from_value(r.get("kind").cloned().unwrap_or(json!("text")))?;
            let mut n = NewItem::new(kind, s(r, "title")?);
            n.text = os(r, "text");
            n.url = os(r, "url");
            n.url_at = r.get("url_at").and_then(Value::as_u64).map(|n| n as u32);
            n.entity_type = os(r, "entity_type");
            n.source = os(r, "source");
            n.folder = ou(r, "folder")?;
            n.fields = fields(r)?.unwrap_or_default();
            if let Some(t) = r.get("tags").and_then(Value::as_array) {
                n.tags = t.iter().filter_map(|x| x.as_str().map(str::to_string)).collect();
            }
            json!(v.add_item(inv, n)?)
        }
        "add_path" => {
            let inv = u(r, "inv")?;
            json!(v.add_path(inv, Path::new(s(r, "path")?), ou(r, "folder")?)?)
        }
        "update_item" => {
            let (inv, item) = (u(r, "inv")?, u(r, "item")?);
            let patch = r.clone();
            let new_fields = fields(r)?;
            v.update_item(inv, item, |i| {
                if let Some(f) = new_fields {
                    i.fields = f;
                }
                if let Some(t) = patch.get("title").and_then(Value::as_str) {
                    i.title = t.to_string();
                }
                if let Some(t) = patch.get("text") {
                    i.text = t.as_str().map(str::to_string);
                }
                if let Some(t) = patch.get("url") {
                    i.url = t.as_str().map(str::to_string);
                }
                if let Some(t) = patch.get("url_at") {
                    i.url_at = t.as_u64().map(|n| n as u32);
                }
                if let Some(t) = patch.get("source") {
                    i.source = t.as_str().filter(|s| !s.is_empty()).map(str::to_string);
                }
                if let Some(t) = patch.get("entity_type") {
                    i.entity_type = t.as_str().filter(|s| !s.is_empty()).map(str::to_string);
                }
                if let Some(t) = patch.get("color") {
                    i.color = t.as_str().filter(|s| !s.is_empty()).map(str::to_string);
                }
                if let Some(b) = patch.get("starred").and_then(Value::as_bool) {
                    i.starred = b;
                }
                if let Some(t) = patch.get("tags").and_then(Value::as_array) {
                    i.tags = t.iter().filter_map(|x| x.as_str().map(str::to_string)).collect();
                }
            })?;
            json!(true)
        }
        "delete_item" => {
            v.delete_item(u(r, "inv")?, u(r, "item")?)?;
            json!(true)
        }
        "restore_item" => {
            v.restore_item(u(r, "inv")?, u(r, "item")?)?;
            json!(true)
        }
        "link" => {
            v.link(u(r, "inv")?, u(r, "from")?, u(r, "to")?, os(r, "label").unwrap_or_default())?;
            json!(true)
        }
        "relabel_link" => {
            v.relabel_link(u(r, "inv")?, u(r, "from")?, u(r, "to")?, os(r, "label").unwrap_or_default())?;
            json!(true)
        }
        "reverse_link" => {
            v.reverse_link(u(r, "inv")?, u(r, "from")?, u(r, "to")?)?;
            json!(true)
        }
        "unlink" => {
            v.unlink(u(r, "inv")?, u(r, "from")?, u(r, "to")?)?;
            json!(true)
        }
        "move" => {
            let x = r.get("x").and_then(Value::as_f64).ok_or_else(|| invalid("x manquant"))?;
            let y = r.get("y").and_then(Value::as_f64).ok_or_else(|| invalid("y manquant"))?;
            v.move_card(u(r, "inv")?, u(r, "item")?, x, y)?;
            json!(true)
        }
        "board_put" => {
            let els = r.get("elements").and_then(Value::as_array).cloned().ok_or_else(|| invalid("elements manquant"))?;
            v.board_put(u(r, "inv")?, els)?;
            json!(true)
        }
        "board_remove" => {
            let ids: Vec<String> = r
                .get("ids")
                .and_then(Value::as_array)
                .ok_or_else(|| invalid("ids manquant"))?
                .iter()
                .filter_map(|x| x.as_str().map(String::from))
                .collect();
            v.board_remove(u(r, "inv")?, &ids)?;
            json!(true)
        }
        "export_file" => {
            let (inv, item) = (u(r, "inv")?, u(r, "item")?);
            let dest = s(r, "path")?;
            let mut f = std::fs::OpenOptions::new().write(true).create_new(true).open(dest)?;
            json!(v.read_file(inv, item, &mut f)?)
        }
        // a stored file read into memory, for previews: nothing decrypted touches the disk
        "read_file" => {
            let (inv, item) = (u(r, "inv")?, u(r, "item")?);
            let max = r.get("max").and_then(Value::as_u64).unwrap_or(64 << 20);
            let size = v.item(inv, item)?.file.map(|f| f.size).ok_or_else(|| invalid("ce n'est pas un fichier"))?;
            if size > max {
                return Err(invalid("fichier trop gros pour un aperçu"));
            }
            let mut buf = Vec::with_capacity(size as usize);
            v.read_file(inv, item, &mut buf)?;
            json!({ "data": base64::engine::general_purpose::STANDARD.encode(&buf) })
        }
        // a part of a stored file, for a video: { inv, item, at, len }
        "read_part" => {
            let n = |k: &str| r.get(k).and_then(Value::as_u64).ok_or_else(|| invalid(&format!("{k} manquant")));
            let part = v.read_part(u(r, "inv")?, u(r, "item")?, n("at")?, n("len")?.min(8 << 20) as usize)?;
            json!({ "data": base64::engine::general_purpose::STANDARD.encode(&part) })
        }
        "checkpoint" => json!(v.checkpoint(u(r, "inv")?, s(r, "message")?)?),
        // manual mode: { inv, on }, then validate { inv, message }, publish and accept { inv }
        "set_manual" => {
            let on = r.get("on").and_then(Value::as_bool).ok_or_else(|| invalid("on manquant"))?;
            v.set_manual(u(r, "inv")?, on)?;
            json!(true)
        }
        "manual_status" => serde_json::to_value(v.manual_status(u(r, "inv")?)?)?,
        "validate" => json!(v.validate(u(r, "inv")?, s(r, "message")?)?),
        "publish" => json!(v.publish(u(r, "inv")?)?),
        "accept" => serde_json::to_value(v.accept_incoming(u(r, "inv")?)?)?,
        "history" => serde_json::to_value(v.history(u(r, "inv")?)?)?,
        "item_history" => {
            let list = v.item_history(u(r, "inv")?, u(r, "item")?)?;
            Value::Array(list.into_iter().map(|(ver, item)| json!({ "version": ver, "item": item })).collect())
        }
        "diff" => {
            let inv = u(r, "inv")?;
            let to = match os(r, "to") {
                Some(t) => Some(t.parse().map_err(invalid)?),
                None => None,
            };
            serde_json::to_value(v.diff(inv, id(r, "from")?, to)?)?
        }
        "restore" => json!(v.restore(u(r, "inv")?, id(r, "version")?)?),
        "tag" => {
            // { inv, name, version? }: the current version by default
            let inv = u(r, "inv")?;
            let version = match os(r, "version") {
                Some(t) => Some(t.parse().map_err(invalid)?),
                None => None,
            };
            if let Some(id) = version {
                // only a version of this project
                v.tree_at(inv, id)?;
            }
            v.tag(inv, s(r, "name")?, version)?;
            json!(true)
        }
        // a new one, or the first one of a vault that has none, which is then encrypted
        "change_password" => {
            let c = credentials(Some(s(r, "password")?.to_string()), os(r, "keyfile"))?.unwrap();
            if v.is_plain() {
                let fast = r.get("fast_kdf").and_then(Value::as_bool).unwrap_or(false);
                v.encrypt(&c, if fast { KdfParams::insecure_fast() } else { KdfParams::default() })?;
                return Ok(json!(true));
            }
            let h = v.header_info();
            let kdf = KdfParams { mem_kib: h.kdf_mem_kib, passes: h.kdf_passes, lanes: h.kdf_lanes };
            v.change_credentials(&c, kdf)?;
            json!(true)
        }
        "create_recovery" => {
            let t = r.get("threshold").and_then(Value::as_u64).unwrap_or(2) as u8;
            let n = r.get("pieces").and_then(Value::as_u64).unwrap_or(3) as u8;
            json!(v.create_recovery(t, n)?)
        }
        "identity" => serde_json::to_value(v.identity()?)?,
        // this vault's face in one investigation: its own key, and a name for there only
        "identity_for" => serde_json::to_value(v.identity_for(u(r, "inv")?)?)?,
        "set_persona_name" => {
            let inv = u(r, "inv")?;
            v.set_persona_name(inv, os(r, "name"))?;
            serde_json::to_value(v.identity_for(inv)?)?
        }
        // ── members, roles and decisions ──
        "members" => serde_json::to_value(v.members_view(u(r, "inv")?)?)?,
        "decisions" => serde_json::to_value(v.decision_log(u(r, "inv")?)?)?,
        "admit_member" => json!(v.admit_member(u(r, "inv")?, s(r, "key")?, s(r, "name")?, role(r)?)?),
        "set_role" => json!(v.set_role(u(r, "inv")?, s(r, "key")?, role(r)?)?),
        "exclude" => json!(v.exclude(u(r, "inv")?, s(r, "key")?)?),
        "approve" => json!(v.approve(u(r, "inv")?, s(r, "decision")?)?),
        "leave" => json!(v.leave(u(r, "inv")?)?),
        "transfer" => json!(v.transfer(u(r, "inv")?, s(r, "key")?)?),
        "set_two_admins" => json!(v.set_two_admins(u(r, "inv")?, r.get("on").and_then(Value::as_bool).unwrap_or(false))?),
        "set_successor" => {
            let days = r.get("days").and_then(Value::as_u64).unwrap_or(90) as u32;
            json!(v.set_successor(u(r, "inv")?, os(r, "key").as_deref(), days)?)
        }
        "claim" => json!(v.claim(u(r, "inv")?)?),
        // the owner answers a claim: still here
        "alive" => json!(v.alive(u(r, "inv")?)?),
        // ── invitation links (made with "create_link", which also opens the address) ──
        "links" => serde_json::to_value(v.links(u(r, "inv")?))?,
        "revoke_link" => {
            v.revoke_link(s(r, "id")?)?;
            json!(true)
        }
        "unlock_link" => {
            v.unlock_link(s(r, "id")?)?;
            json!(true)
        }
        "requests" => serde_json::to_value(v.requests(u(r, "inv")?))?,
        "accept_request" => {
            v.accept_request(s(r, "link")?, s(r, "key")?)?;
            json!(true)
        }
        "refuse_request" => {
            v.refuse_request(s(r, "link")?, s(r, "key")?)?;
            json!(true)
        }
        "alerts" => serde_json::to_value(v.alerts())?,
        "clear_alerts" => {
            v.clear_alerts()?;
            json!(true)
        }
        // the picture a member shares, base64
        "member_photo" => {
            let b64 = base64::engine::general_purpose::STANDARD;
            json!(v.member_photo(u(r, "inv")?, s(r, "key")?)?.map(|p| b64.encode(p)))
        }
        // the account changed on the device (name, photo)
        "account_changed" => {
            v.reload_account()?;
            json!(true)
        }
        "share" => {
            let kdf = if r.get("fast_kdf").and_then(Value::as_bool).unwrap_or(false) {
                KdfParams::insecure_fast()
            } else {
                KdfParams::default()
            };
            let invs: Vec<Uuid> = match r.get("invs") {
                Some(l) => serde_json::from_value(l.clone())?,
                None => vec![u(r, "inv")?],
            };
            json!(v.share_many(&invs, Path::new(s(r, "path")?), kdf)?)
        }
        // one's own copy, with one's place in each project: { invs (none: all), path, password }
        "backup" => {
            let kdf = if r.get("fast_kdf").and_then(Value::as_bool).unwrap_or(false) {
                KdfParams::insecure_fast()
            } else {
                KdfParams::default()
            };
            let invs: Vec<Uuid> = r.get("invs").cloned().map(serde_json::from_value).transpose()?.unwrap_or_default();
            json!(v.back_up(&invs, Path::new(s(r, "path")?), s(r, "password")?, kdf)?)
        }
        "is_backup" => json!(v.is_backup()),
        // what a file holds and what would become of it here, before taking anything
        "look_into" => serde_json::to_value(v.look_into(Path::new(s(r, "path")?), s(r, "code")?)?)?,
        // { path, code, picks: [{ investigation, update (a copy to update) }] (none: all) }
        "receive" => {
            let (path, code) = (Path::new(s(r, "path")?), s(r, "code")?);
            serde_json::to_value(match r.get("picks") {
                Some(p) => v.receive_picked(path, code, &serde_json::from_value::<Vec<hush_core::Pick>>(p.clone())?)?,
                None => v.receive(path, code)?,
            })?
        }
        // one's own copies, and the original each could go into
        "copies" => serde_json::to_value(v.copies()?)?,
        "preview_merge" => serde_json::to_value(v.preview_merge(u(r, "inv")?, u(r, "into")?)?)?,
        "merge_copy" => serde_json::to_value(v.merge_copy(u(r, "inv")?, u(r, "into")?)?)?,
        "resolve_conflict" => {
            let take = match s(r, "take")? {
                "theirs" => true,
                "ours" => false,
                x => return Err(invalid(format!("« take » vaut theirs ou ours, pas {x}"))),
            };
            v.resolve_conflict(u(r, "inv")?, u(r, "item")?, take)?;
            json!(true)
        }
        other => return Err(invalid(format!("opération inconnue : {other}"))),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn call(v: &mut Vault, r: Value) -> Value {
        dispatch(v, &r).unwrap_or_else(|e| panic!("{r}: {}", e.message))
    }

    #[test]
    fn the_page_of_places_has_what_it_draws() {
        let dir = tempfile::tempdir().unwrap();
        let options = CreateOptions { name: "Test".into(), credentials: Some(Credentials::password("test")), kdf: KdfParams::insecure_fast(), author: "renard".into() };
        let mut v = Vault::create(&dir.path().join("t.hush"), options).unwrap();
        let atlas = call(&mut v, json!({ "op": "atlas", "lang": "fr" }));
        assert!(["rings", "dots", "countries"].iter().all(|k| atlas[k].as_array().is_some_and(|a| a.len() > 200)));
        let seen = call(&mut v, json!({ "op": "cities_in", "lang": "fr", "lat": [48, 49], "lon": [2, 3], "most": 1 }));
        assert_eq!((seen[0]["name"].as_str(), seen.as_array().unwrap().len()), (Some("Paris"), 1));
        assert!(dispatch(&mut v, &json!({ "op": "cities_in", "lang": "fr", "lat": 48 })).is_err());
    }

    #[test]
    fn a_milestone_goes_on_the_version_asked_for() {
        let dir = tempfile::tempdir().unwrap();
        let options = CreateOptions { name: "Test".into(), credentials: Some(Credentials::password("test")), kdf: KdfParams::insecure_fast(), author: "renard".into() };
        let mut v = Vault::create(&dir.path().join("t.hush"), options).unwrap();
        let inv = call(&mut v, json!({ "op": "create_investigation", "title": "Projet" }));
        let old = call(&mut v, json!({ "op": "checkpoint", "inv": inv, "message": "première piste" }));
        let now = call(&mut v, json!({ "op": "checkpoint", "inv": inv, "message": "la suite" }));
        assert_ne!(old, now);

        call(&mut v, json!({ "op": "tag", "inv": inv, "name": "ancien", "version": old }));
        call(&mut v, json!({ "op": "tag", "inv": inv, "name": "actuel" }));
        let tags = call(&mut v, json!({ "op": "investigation", "inv": inv }))["tags"].clone();
        assert_eq!(tags, json!({ "ancien": old, "actuel": now }));

        // not a version, or one of another project
        let other = call(&mut v, json!({ "op": "create_investigation", "title": "Autre" }));
        let theirs = call(&mut v, json!({ "op": "checkpoint", "inv": other, "message": "ailleurs" }));
        for bad in [json!("zz"), theirs] {
            assert!(dispatch(&mut v, &json!({ "op": "tag", "inv": inv, "name": "x", "version": bad })).is_err());
        }
    }
}
