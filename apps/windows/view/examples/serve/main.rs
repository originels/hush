//! The Windows app's screens in a browser, on any system, over a vault made for the occasion:
//!   python3 apps/windows/prepare.py && cargo run --example serve
//! then http://127.0.0.1:8792 (password: essai-hush), or :8793 as someone who has no account yet and does not
//! own these projects. For development only: it is not in the app.

#[path = "../../tests/demo/mod.rs"]
mod demo;

use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::path::{Component, Path};

use hush_view::{web_address, Device, Fail, KdfParams, Session};
use serde_json::{json, Value};

/// The app's own (app/tauri.conf.json), with this server in the place of Tauri.
const CSP: &str = "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' blob:; media-src blob:; frame-src blob:; connect-src 'self'";

/// Also `?lang=ar`, to see another language, `?update=quit` or `password` for a new version that does not exist, and `?frame=ten` or `linux` for the window of another system.
const BRIDGE: &str = r#"const asked = new URLSearchParams(location.search).get("lang");
if (asked) Object.defineProperty(navigator, "languages", { value: [asked] });
const framing = new URLSearchParams(location.search).get("frame"), three = ["minimize", "maximize", "close"];
const pretend = async what => {
  if (what === "way") return new URLSearchParams(location.search).get("update");
  if (what === "look") return { version: "9.0.0", file: "Hush", size: 100, sha256: "" };
  if (what === "fetch") for (let n = 0; n < 100; n += 5) { arrived(n); await new Promise(r => setTimeout(r, 100)); }
  return true;
};
window.__TAURI__ = { core: { invoke: async (cmd, args) => {
  if (cmd === "frame") return { style: framing === "linux" ? "linux" : "windows", round: !!framing, maximized: false, start: [], end: three };
  if (cmd === "maximize_at") return;
  if (cmd.startsWith("update_")) return pretend(cmd.slice(7));
  const r = await fetch("/call/" + cmd, { method: "POST", body: JSON.stringify(args || {}) });
  if (!r.ok) throw await r.json();
  return r.headers.get("content-type") === "application/json" ? r.json() : r.arrayBuffer();
} } };"#;

/// Files of each kind to add, beside the vault.
fn files(vault: &str) -> Vec<String> {
    const GUIDE: &str = "# Guide\n\nUn *texte* **mis en forme**, du `code`, un [site](https://originels.github.io/hush/) et <b>rien d'autre</b>.\n\n- un\n  - deux\n1. trois\n\n> cité\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n```\nlet x = 1;\n```\n";
    let page = "BT /F1 40 Tf 40 100 Td (Hush) Tj ET";
    let objects = ["<</Type/Catalog/Pages 2 0 R>>".into(), "<</Type/Pages/Kids[3 0 R]/Count 1>>".into(),
        "<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 200]/Contents 4 0 R/Resources<</Font<</F1 5 0 R>>>>>>".into(),
        format!("<</Length {}>>stream\n{page}\nendstream", page.len()), "<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>".to_string()];
    let (mut pdf, mut table) = (String::from("%PDF-1.4\n"), String::from("0000000000 65535 f \n"));
    for (n, o) in objects.iter().enumerate() {
        table += &format!("{:010} 00000 n \n", pdf.len());
        pdf += &format!("{} 0 obj{o}endobj\n", n + 1);
    }
    let at = pdf.len();
    pdf += &format!("xref\n0 6\n{table}trailer<</Size 6/Root 1 0 R>>\nstartxref\n{at}\n%%EOF\n");
    let mut all = vec![demo::file(vault)];
    for (name, content) in [("guide.md", GUIDE), ("page.pdf", &pdf), ("facture.pdf.exe", "MZ")] {
        let p = Path::new(vault).with_file_name(name);
        std::fs::write(&p, content).unwrap();
        all.push(p.to_string_lossy().into_owned());
    }
    // one of one's own, a video for example
    all.extend(std::env::var("HUSH_TRY_FILE"));
    all
}

fn call(s: &Session, vault: &str, cmd: &str, a: &Value) -> Result<(Vec<u8>, &'static str), Fail> {
    let text = |k: &str| a[k].as_str().map(String::from);
    let id = |k: &str| a[k].as_str().and_then(|s| s.parse().ok()).unwrap_or_default();
    let ids: Vec<_> = a["invs"].as_array().into_iter().flatten().filter_map(|x| x.as_str()?.parse().ok()).collect();
    // a bare name is a file beside the vault
    let file = Path::new(vault).with_file_name(text("path").unwrap_or_default()).to_string_lossy().into_owned();
    let v = match cmd {
        // a vault first, then its backup
        "pick" if s.projects().is_ok() => json!(Path::new(vault).with_file_name("Sauvegarde.hush")),
        "pick" => json!(vault),
        "given" => Value::Null,
        "info" => Session::info(&file)?,
        // a file made for the occasion, in the folder of the vault
        "pick_files" => json!(files(vault)),
        "place" => json!(Path::new(vault).with_file_name(format!("{}.hush", text("name").unwrap_or_default()))),
        "account" => s.account()?,
        "create_account" => s.create_account(&text("name").unwrap_or_default())?,
        "create" => s.create(&text("path").unwrap_or_default(), &text("name").unwrap_or_default(), text("password"), KdfParams::insecure_fast())?,
        "set_name" => s.set_name(&text("name").unwrap_or_default())?,
        "set_name_here" => s.set_name_here(id("inv"), &text("name").unwrap_or_default())?,
        "photo" => return Ok((s.photo()?, "application/octet-stream")),
        "set_photo" => s.set_photo(&serde_json::from_value::<Vec<u8>>(a["photo"].clone())?)?,
        "share_photo" => s.share_photo(a["on"] == true)?,
        "rename_vault" => s.rename_vault(&text("name").unwrap_or_default())?,
        "change_password" => s.change_password(text("password").unwrap_or_default(), KdfParams::insecure_fast())?,
        "show_folder" => json!(println!("folder of {}", text("path").unwrap_or_default())),
        "projects" => s.projects()?,
        "create_project" => json!(s.create_project(&text("title").unwrap_or_default())?),
        "change" => s.change(id("inv"), serde_json::from_value(a["steps"].clone())?)?,
        "rename_project" => s.rename_project(id("inv"), &text("title").unwrap_or_default())?,
        "delete_project" => s.delete_project(id("inv"))?,
        "back_up" => json!(s.back_up(&ids, &text("path").unwrap_or_default(), &text("password").unwrap_or_default(), KdfParams::insecure_fast())?),
        "share" => json!(s.share(&ids, &text("path").unwrap_or_default(), KdfParams::insecure_fast())?),
        "strength" => json!(Session::strength(&text("password").unwrap_or_default())),
        "content" => return Ok((s.content(id("inv"), id("item"))?, "application/octet-stream")),
        // nothing is opened here: the terminal says what would be
        "open_file" => json!(println!("open {}", s.copy(id("inv"), id("item"))?.display())),
        "open_link" => json!(println!("open {}", web_address(&text("url").unwrap_or_default())?)),
        "export" => {
            let to = Path::new(vault).with_file_name(s.file_name(id("inv"), id("item"))?);
            s.export(id("inv"), id("item"), to.to_str().unwrap())?;
            println!("exported {}", to.display());
            json!(true)
        }
        "look_into" => s.look_into(&file, &text("secret").unwrap_or_default())?,
        "receive" => s.receive(&file, &text("secret").unwrap_or_default(), serde_json::from_value(a["picks"].clone())?)?,
        "unsaved" => json!(s.unsaved()),
        "open" => s.open(&file, text("password"), text("keyfile"), serde_json::from_value(a["pieces"].clone())?)?,
        "project" => s.project(id("inv"))?,
        "same" => s.same(id("inv"), &serde_json::from_value::<Vec<hush_view::Looked>>(a["values"].clone())?, serde_json::from_value(a["except"].clone())?)?,
        "timeline" => s.timeline(id("inv"), serde_json::from_value(a["how"].clone())?)?,
        "read_dates" => Session::read_dates(&serde_json::from_value::<Vec<hush_view::Field>>(a["dates"].clone())?, serde_json::from_value(a["how"].clone())?),
        "atlas" => json!(hush_view::atlas(a["lang"].as_str().unwrap_or(""))),
        "sights" => json!(hush_view::sights(&serde_json::from_value::<Vec<hush_view::Card>>(a["cards"].clone())?, a["lang"].as_str().unwrap_or(""))),
        "area" => json!(hush_view::area(&serde_json::from_value(a["ask"].clone())?)),
        "ips" => s.ips(&serde_json::from_value::<Vec<String>>(a["ips"].clone())?),
        "explore" => s.explore(&a["ask"])?,
        "register" => s.register(&text("ip").unwrap_or_default())?,
        "streets" => hush_view::streets::answer(&a["ask"], hush_view::fold).map_err(|f| Fail { code: f.code(), message: "rues indisponibles".into() })?,
        "cities_in" => {
            let two = |k: &str| (a[k][0].as_f64().unwrap(), a[k][1].as_f64().unwrap());
            json!(hush_view::cities_in(a["lang"].as_str().unwrap_or(""), two("lat"), two("lon"), a["most"].as_u64().unwrap() as usize))
        }
        "places" => s.places(id("inv"), a["lang"].as_str().unwrap_or(""))?,
        "history" => s.history(id("inv"))?,
        "diff" => s.diff(id("inv"), &text("from").unwrap_or_default())?,
        "item_history" => s.item_history(id("inv"), id("item"))?,
        "value_history" => s.value_history(id("inv"), id("item"), text("name"))?,
        "members" => s.members(id("inv"))?,
        "decide" => s.decide(id("inv"), serde_json::from_value(a["what"].clone())?)?,
        "member_photo" => return Ok((s.member_photo(id("inv"), &text("key").unwrap_or_default())?, "application/octet-stream")),
        "create_link" => s.create_link(id("inv"), serde_json::from_value(a["options"].clone())?)?,
        "manual" => s.manual(id("inv"), serde_json::from_value(a["what"].clone())?)?,
        "sync_info" => s.sync_info(serde_json::from_value(a["inv"].clone())?)?,
        "tor" => json!(s.tor(serde_json::from_value(a["way"].clone())?)?),
        "sync" => s.sync(id("inv"))?,
        "join" => s.join(&text("code").unwrap_or_default(), text("password"))?,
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
    let made = demo::make_on(&path, true, maker.clone());
    let (_, _, code) = demo::files(&path, maker.clone());
    let first = Session::new(maker);
    first.open(path.to_str().unwrap(), Some(demo::PASSWORD.into()), None, None).unwrap();
    demo::clash(&first, &path, &made);
    first.close();
    if owner {
        demo::people(&path, device.clone(), made.project);
    }
    let vault = path.to_str().unwrap().to_string();
    let ui = Path::new(env!("CARGO_MANIFEST_DIR")).join("../ui");
    let s = Session::new(device);
    let l = TcpListener::bind(("127.0.0.1", port)).unwrap();
    println!("http://127.0.0.1:{port}  ·  {}  ·  Sauvegarde.hush: {}  ·  Partage.hush: {code}", demo::PASSWORD, demo::BACKUP);
    // some answers wait on Tor for a minute: the others do not wait for them
    std::thread::scope(|t| {
        for c in l.incoming().flatten() {
            let (s, vault, ui) = (&s, &vault, &ui);
            t.spawn(move || answer(c, s, vault, ui).unwrap_or_else(|e| eprintln!("{e}")));
        }
    });
}

fn main() {
    std::thread::spawn(|| listen(8793, false));
    listen(8792, true);
}
