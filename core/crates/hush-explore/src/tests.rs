//! Against a service made for the occasion, on this device: nothing leaves it.

use std::io::{BufRead, BufReader, Read, Write};
use std::net::TcpListener;
use std::sync::OnceLock;

use hush_core::{CreateOptions, Credentials, Device, KdfParams};

use super::*;

const PNG: &[u8] = &[0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3];

/// What was asked of it, whole: the first line, the headers, the body.
fn service() -> &'static Mutex<Vec<String>> {
    static ASKED: OnceLock<Mutex<Vec<String>>> = OnceLock::new();
    ASKED.get_or_init(|| {
        let l = TcpListener::bind("127.0.0.1:0").unwrap();
        std::env::set_var("HUSH_FAKE_API", l.local_addr().unwrap().port().to_string());
        std::thread::spawn(move || {
            for c in l.incoming().flatten() {
                let mut r = BufReader::new(c.try_clone().unwrap());
                let (mut all, mut long) = (String::new(), 0);
                loop {
                    let mut line = String::new();
                    r.read_line(&mut line).unwrap();
                    if let Some(n) = line.to_lowercase().strip_prefix("content-length:") {
                        long = n.trim().parse().unwrap();
                    }
                    if line.trim().is_empty() {
                        break;
                    }
                    all += &line;
                }
                let mut body = vec![0; long];
                r.read_exact(&mut body).unwrap();
                all += &String::from_utf8_lossy(&body);
                let path = all.split(' ').nth(1).unwrap_or_default().to_string();
                ASKED.get().unwrap().lock().unwrap().push(all);
                let (status, kind, body): (&str, &str, Vec<u8>) = match path.split('?').next().unwrap() {
                    "/v1/contacts" => ("200 OK", "application/json", PEOPLE.into()),
                    "/v1/post" => ("200 OK", "application/json", r#"["a.exemple.org","b.exemple.org"]"#.into()),
                    "/key" => ("401 No", "application/json", "{}".into()),
                    "/many" => ("429 No", "application/json", "{}".into()),
                    "/none" => ("404 No", "application/json", "{}".into()),
                    "/tor" => ("403 No", "text/html", "<html>".into()),
                    "/page" => ("200 OK", "text/html", "<html>".into()),
                    "/away" => ("302 Found", "text/plain", vec![]),
                    "/lina.png" => ("200 OK", "image/png", PNG.into()),
                    "/bad.png" => ("200 OK", "image/svg+xml", "<svg/>".into()),
                    _ => ("500 No", "text/plain", vec![]),
                };
                let mut c = c;
                write!(c, "HTTP/1.1 {status}\r\nContent-Type: {kind}\r\nLocation: https://ailleurs.exemple.org/\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", body.len()).unwrap();
                c.write_all(&body).unwrap();
            }
        });
        Mutex::default()
    })
}

const PEOPLE: &str = r#"{"total": 3, "data": {"items": [
 {"id": "r-1", "email": "contact@exemple.org", "nom": "Accueil", "ville": "Lyon", "vu_le": "2024-03-12", "photo": "https://images.exemple.org/bad.png"},
 {"id": "r-2", "email": "lina@exemple.org", "nom": "Lina M.", "ville": "Grenoble", "vu_le": "2025-01-20", "photo": "https://images.exemple.org/lina.png"},
 {"id": "r-3", "email": "LINA@exemple.org", "nom": "Lina M.", "ville": "Paris", "vu_le": null}]}}"#;

fn vault_at(dir: &std::path::Path, device: &Device, password: Option<&str>) -> Mutex<Vault> {
    let o = CreateOptions { name: "Test".into(), credentials: password.map(Credentials::password), kdf: KdfParams::insecure_fast(), author: "renard".into() };
    device.account().unwrap().is_none().then(|| device.create_account("renard").unwrap());
    Mutex::new(Vault::create_on(&dir.join("t.hush"), o, device.clone()).unwrap())
}

fn a_service(path: &str) -> Value {
    json!({ "name": "Annuaire", "base": "https://api.exemple.org/", "place": "head", "field": "X-Api-Key", "key": "tres-secret", "tor": true,
        "searches": [{ "name": "Contacts", "path": path, "link": "trouvé",
            "roles": { "email": "title", "nom": "field:Nom complet", "ville": "field:Ville", "vu_le": "field:Date", "photo": "photo" } }] })
}

#[test]
fn a_search_becomes_cards() {
    service();
    let dir = tempfile::tempdir().unwrap();
    let device = Device::memory();
    let v = vault_at(dir.path(), &device, Some("test"));
    let e = Explorer::default();
    let go = |q: Value| e.answer(&v, None, &q).unwrap_or_else(|f| panic!("{q}: {}", f.message()));

    let book = go(json!({ "op": "keep", "services": [a_service("/v1/contacts?domaine={domaine}")] }));
    assert!(!book.to_string().contains("tres-secret"));
    let s = &book["services"][0];
    assert_eq!((s["has_key"].as_bool(), s["host"].as_str()), (Some(true), Some("api.exemple.org")));

    // written without the key by the screen, which keeps it
    let mut again = book.clone();
    again["op"] = "keep".into();
    assert_eq!(go(again)["services"][0]["has_key"], true);

    let tried = go(json!({ "op": "try", "service": s, "search": s["searches"][0], "values": { "domaine": "exemple.org" } }));
    assert_eq!((tried["list"].as_str(), tried["count"].as_u64()), (Some("data.items"), Some(3)));
    assert_eq!(tried["roles"], json!({ "email": "title", "id": "", "nom": "field:Nom complet", "photo": "photo", "ville": "field:Ville", "vu_le": "field:Date" }));

    let (inv, domain, contact) = {
        let mut v = v.lock().unwrap();
        let inv = v.create_investigation("Projet").unwrap();
        let domain = v.add_item(inv, hush_core::NewItem::entity("domaine", "exemple.org")).unwrap();
        v.move_card(inv, domain, 100.0, 100.0).unwrap();
        let contact = v.add_item(inv, hush_core::NewItem { fields: vec![hush_core::Field::new("Ville", "Paris")], ..hush_core::NewItem::entity("e-mail", "Contact@exemple.org") }).unwrap();
        v.save().unwrap();
        (inv, domain, contact)
    };
    let run = go(json!({ "op": "run", "inv": inv, "service": s["id"], "search": s["searches"][0]["id"], "values": { "domaine": "a&b=c d" }, "from": domain }));
    // one value stays one value, and the key went in its header
    let asked = service().lock().unwrap().iter().rev().find(|a| a.contains("a%26b")).unwrap().clone();
    assert!(asked.starts_with("GET /v1/contacts?domaine=a%26b%3Dc%20d HTTP") && asked.to_lowercase().contains("x-api-key: tres-secret"), "{asked}");
    let found = run["found"].as_array().unwrap();
    // twice the same address: one result, with both cities
    assert_eq!(found.len(), 2);
    assert_eq!(found[0]["same"]["item"], json!(contact));
    assert_eq!(found[1]["same"], Value::Null);
    let cities: Vec<_> = found[1]["fields"].as_array().unwrap().iter().filter(|f| f["name"].as_str().unwrap().starts_with("Ville")).map(|f| f["value"].clone()).collect();
    assert_eq!(cities, ["Grenoble", "Paris"]);

    let before = v.lock().unwrap().history(inv).unwrap().len();
    let picks = json!([{ "found": found[0], "into": contact }, { "found": found[1] }]);
    let out = go(json!({ "op": "add", "inv": inv, "service": s["id"], "picks": picks, "from": domain, "link": "trouvé", "source": "Annuaire, 26/12/2026" }));
    assert_eq!((out["added"].as_array().unwrap().len(), &out["completed"], out["images"].as_array().unwrap().len(), out["missing"].as_u64()), (1, &json!([contact]), 1, Some(1)));
    // an image is asked without the key
    let asked = service().lock().unwrap().iter().find(|a| a.contains("/lina.png")).unwrap().to_lowercase();
    assert!(!asked.contains("tres-secret") && !asked.contains("x-api-key"));

    let mut v = v.lock().unwrap();
    assert_eq!(v.history(inv).unwrap().len(), before + 1, "one version, undone at once");
    let old = v.item(inv, contact).unwrap();
    assert_eq!((old.field("Ville"), old.field("Ville #2"), old.source.as_deref()), (Some("Paris"), Some("Lyon"), Some("Annuaire, 26/12/2026")));
    let lina: Uuid = serde_json::from_value(out["added"][0].clone()).unwrap();
    let card = v.item(inv, lina).unwrap();
    let image = v.item(inv, card.photo.unwrap()).unwrap();
    assert_eq!((image.kind, image.title.as_str()), (ItemKind::Image, "lina.png"));
    let tree = v.investigation(inv).unwrap();
    assert!(tree.links.iter().any(|l| l.from == domain && l.to == lina && l.label == "trouvé"));
    assert_eq!((tree.layout[&lina].x, tree.layout[&lina].y), (480.0, 100.0));
    assert_eq!(tree.board[&format!("flags-{}", image.uuid)]["flags"]["aside"], true);
    drop(v);

    // nothing of the service nor of its key is in the file, nor in clear on the device
    let bytes = std::fs::read(dir.path().join("t.hush")).unwrap();
    assert!(!bytes.windows(11).any(|w| w == b"tres-secret"));
    if let Device::Memory(m) = &device {
        assert!(m.lock().unwrap().values().all(|t| !t.contains("tres-secret") && !t.contains("api.exemple")));
    }
}

use hush_core::ItemKind;

#[test]
fn a_key_stays_with_its_address() {
    service();
    let dir = tempfile::tempdir().unwrap();
    let v = vault_at(dir.path(), &Device::memory(), Some("test"));
    let e = Explorer::default();
    let mut book = e.answer(&v, None, &json!({ "op": "keep", "services": [a_service("/v1/contacts?d={d}")] })).unwrap();
    book["op"] = "keep".into();
    book["services"][0]["base"] = "https://autre.exemple.org".into();
    let moved = e.answer(&v, None, &book).unwrap();
    assert_eq!(moved["services"][0]["has_key"], false);
    let s = &moved["services"][0];
    let asked = e.answer(&v, None, &json!({ "op": "try", "service": s, "search": s["searches"][0], "values": { "d": "x" } }));
    assert!(matches!(asked, Err(Fault::NoKey)));
}

#[test]
fn a_vault_without_a_password_keeps_no_key() {
    let dir = tempfile::tempdir().unwrap();
    let v = vault_at(dir.path(), &Device::memory(), None);
    let e = Explorer::default();
    let mut s = a_service("/v1/contacts?d={d}");
    assert!(e.answer(&v, None, &json!({ "op": "keep", "services": [s] })).is_err());
    s["place"] = "none".into();
    let kept = e.answer(&v, None, &json!({ "op": "keep", "services": [s] })).unwrap();
    assert_eq!((&kept["plain"], &kept["services"][0]["has_key"]), (&json!(true), &json!(false)));
    // a password later: what was in clear is still read, then sealed
    let v = Mutex::new({ let mut v = v.into_inner().unwrap(); v.encrypt(&Credentials::password("test"), KdfParams::insecure_fast()).unwrap(); v });
    assert_eq!(e.answer(&v, None, &json!({ "op": "book" })).unwrap()["services"][0]["name"], "Annuaire");
}

#[test]
fn each_refusal_has_its_word() {
    service();
    let dir = tempfile::tempdir().unwrap();
    let v = vault_at(dir.path(), &Device::memory(), Some("test"));
    let e = Explorer::default();
    let ask = |path: &str| {
        let s = a_service(path);
        e.answer(&v, None, &json!({ "op": "try", "service": s, "search": s["searches"][0], "values": { "d": "x", "vide": " " } })).map_err(|f| f.code())
    };
    for (path, code) in [("/key?d={d}", "bad_key"), ("/many?d={d}", "limit"), ("/none?d={d}", "unknown"), ("/tor?d={d}", "tor_refused"), ("/page?d={d}", "unreadable"), ("/away?d={d}", "moved_address"),
        ("/oups?d={d}", "down"), ("/v1/contacts", "search_path"), ("@ailleurs.org/{d}", "search_path"), ("/v1/{vide}", "empty_box")] {
        assert_eq!(ask(path), Err(code), "{path}");
    }
    // the key in the address, a body, and bare values
    let mut s = a_service("/v1/post");
    s["place"] = "url".into();
    s["field"] = "api_key".into();
    s["searches"][0]["post"] = true.into();
    s["searches"][0]["body"] = r#"{"nom": "{nom}", "max": 10}"#.into();
    let r = e.answer(&v, None, &json!({ "op": "try", "service": s, "search": s["searches"][0], "values": { "nom": "a\"b" } })).unwrap();
    assert_eq!((r["first"].clone(), r["count"].as_u64()), (json!({ "valeur": "a.exemple.org" }), Some(2)));
    let asked = service().lock().unwrap().iter().find(|a| a.starts_with("POST")).unwrap().clone();
    assert!(asked.starts_with("POST /v1/post?api_key=tres-secret ") && asked.ends_with(r#"{"nom": "a\"b", "max": 10}"#), "{asked}");
}
