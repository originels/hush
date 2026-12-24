//! The Windows app's screens in a browser, on any system, over a vault made for the occasion:
//!   python3 apps/windows/prepare.py && cargo run --example serve
//! then http://127.0.0.1:8792 (password: essai-hush), or :8793 as someone who has no account yet and does not
//! own these projects. For development only: it is not in the app.

#[path = "../../tests/demo/mod.rs"]
mod demo;

use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::path::{Component, Path};

use hush_view::{Device, Fail, KdfParams, Session};
use serde_json::{json, Value};

/// The app's own (app/tauri.conf.json), with this server in the place of Tauri.
const CSP: &str = "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' blob:; connect-src 'self'";

/// Also `?lang=ar`, to see another language.
const BRIDGE: &str = r#"const asked = new URLSearchParams(location.search).get("lang");
if (asked) Object.defineProperty(navigator, "languages", { value: [asked] });
window.__TAURI__ = { core: { invoke: async (cmd, args) => {
  const r = await fetch("/call/" + cmd, { method: "POST", body: JSON.stringify(args || {}) });
  if (!r.ok) throw await r.json();
  return r.headers.get("content-type") === "application/json" ? r.json() : r.arrayBuffer();
} } };"#;

fn call(s: &Session, vault: &str, cmd: &str, a: &Value) -> Result<(Vec<u8>, &'static str), Fail> {
    let text = |k: &str| a[k].as_str().map(String::from);
    let id = |k: &str| a[k].as_str().and_then(|s| s.parse().ok()).unwrap_or_default();
    // a bare name is a file beside the vault
    let file = Path::new(vault).with_file_name(text("path").unwrap_or_default()).to_string_lossy().into_owned();
    let v = match cmd {
        // a vault first, then its backup
        "pick" if s.projects().is_ok() => json!(Path::new(vault).with_file_name("Sauvegarde.hush")),
        "pick" => json!(vault),
        "given" => Value::Null,
        "info" => Session::info(&file)?,
        // a file made for the occasion, in the folder of the vault
        "pick_files" => json!([demo::file(vault)]),
        "place" => json!(Path::new(vault).with_file_name(format!("{}.hush", text("name").unwrap_or_default()))),
        "account" => s.account()?,
        "create_account" => s.create_account(&text("name").unwrap_or_default())?,
        "create" => s.create(&text("path").unwrap_or_default(), &text("name").unwrap_or_default(), text("password").unwrap_or_default(), KdfParams::insecure_fast())?,
        "projects" => s.projects()?,
        "create_project" => json!(s.create_project(&text("title").unwrap_or_default())?),
        "change" => s.change(id("inv"), serde_json::from_value(a["steps"].clone())?)?,
        "look_into" => s.look_into(&file, &text("secret").unwrap_or_default())?,
        "receive" => s.receive(&file, &text("secret").unwrap_or_default(), serde_json::from_value(a["picks"].clone())?)?,
        "unsaved" => json!(s.unsaved()),
        "open" => s.open(&file, text("password"), text("keyfile"))?,
        "project" => s.project(id("inv"))?,
        "picture" => return Ok((s.picture(id("inv"), id("item"))?, "application/octet-stream")),
        _ => {
            s.close();
            Value::Null
        }
    };
    Ok((v.to_string().into_bytes(), "application/json"))
}

fn answer(mut c: TcpStream, s: &Session, vault: &str, ui: &Path) -> std::io::Result<()> {
    let mut r = BufReader::new(c.try_clone()?);
    let mut first = String::new();
    r.read_line(&mut first)?;
    let mut len = 0;
    loop {
        let mut h = String::new();
        if r.read_line(&mut h)? == 0 || h.trim().is_empty() {
            break;
        }
        if let Some(v) = h.to_lowercase().strip_prefix("content-length:") {
            len = v.trim().parse().unwrap_or(0);
        }
    }
    let path = first.split(' ').nth(1).unwrap_or("/").split('?').next().unwrap_or("/");
    let (code, kind, body) = if let Some(cmd) = path.strip_prefix("/call/") {
        let mut b = vec![0; len];
        r.read_exact(&mut b)?;
        match call(s, vault, cmd, &serde_json::from_slice(&b).unwrap_or_default()) {
            Ok((b, kind)) => (200, kind, b),
            Err(e) => (400, "application/json", serde_json::to_vec(&e)?),
        }
    } else if path == "/bridge.js" {
        (200, "text/javascript", BRIDGE.into())
    } else {
        let name = if path == "/" { "index.html" } else { &path[1..] };
        let inside = Path::new(name).components().all(|p| matches!(p, Component::Normal(_)));
        match std::fs::read(ui.join(name)) {
            Ok(b) if inside => match name.rsplit('.').next() {
                Some("html") => (200, "text/html; charset=utf-8", String::from_utf8_lossy(&b).replacen("<script", "<script src=\"bridge.js\"></script><script", 1).into()),
                Some("js") => (200, "text/javascript; charset=utf-8", b),
                Some("css") => (200, "text/css; charset=utf-8", b),
                Some("svg") => (200, "image/svg+xml", b),
                _ => (200, "application/octet-stream", b),
            },
            _ => (404, "text/plain", vec![]),
        }
    };
    write!(c, "HTTP/1.1 {code} -\r\nContent-Type: {kind}\r\nContent-Length: {}\r\nCache-Control: no-store\r\nContent-Security-Policy: {CSP}\r\nConnection: close\r\n\r\n", body.len())?;
    c.write_all(&body)
}

fn listen(port: u16, owner: bool) {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("Essai.hush");
    // the accounts are forgotten at the end
    let device = Device::memory();
    let maker = if owner { device.clone() } else { Device::memory() };
    demo::make_on(&path, true, maker.clone());
    let (_, _, code) = demo::files(&path, maker);
    let vault = path.to_str().unwrap().to_string();
    let ui = Path::new(env!("CARGO_MANIFEST_DIR")).join("../ui");
    let s = Session::new(device);
    let l = TcpListener::bind(("127.0.0.1", port)).unwrap();
    println!("http://127.0.0.1:{port}  ·  {}  ·  Sauvegarde.hush: {}  ·  Partage.hush: {code}", demo::PASSWORD, demo::BACKUP);
    for c in l.incoming().flatten() {
        if let Err(e) = answer(c, &s, &vault, &ui) {
            eprintln!("{e}");
        }
    }
}

fn main() {
    std::thread::spawn(|| listen(8793, false));
    listen(8792, true);
}
