//! Files out of the vault, the trash, folders, and projects renamed, deleted, backed up and shared.
mod demo;

use hush_view::{web_address, Device, KdfParams, Session, Step};
use serde_json::{json, Value};
use uuid::Uuid;

const PHRASE: &str = "six mots pour une bonne sauvegarde";

struct Open {
    dir: tempfile::TempDir,
    demo: demo::Demo,
    s: Session,
}

fn mine() -> Open {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("Essai.hush");
    let device = Device::memory();
    let demo = demo::make_on(&path, true, device.clone());
    let s = Session::new(device);
    s.open(path.to_str().unwrap(), Some(demo::PASSWORD.into()), None, None).unwrap();
    Open { dir, demo, s }
}

impl Open {
    fn at(&self, name: &str) -> String {
        self.dir.path().join(name).to_str().unwrap().into()
    }

    fn change(&self, v: Value) -> Value {
        let steps: Vec<Step> = serde_json::from_value(v).unwrap();
        let out = self.s.change(self.demo.project, steps).unwrap();
        assert_eq!((&out["failed"], &out["unsaved"]), (&Value::Null, &json!(false)));
        out
    }

    fn item(&self, title: &str) -> Uuid {
        let p = self.s.project(self.demo.project).unwrap();
        let i = p["items"].as_array().unwrap().iter().find(|i| i["title"] == title).unwrap();
        i["uuid"].as_str().unwrap().parse().unwrap()
    }

    fn add(&self, name: &str) -> Uuid {
        std::fs::write(self.at(name), "contenu").unwrap();
        let out = self.change(json!([{ "op": "add_file", "path": self.at(name), "x": 0, "y": 0 }]));
        out["added"][0].as_str().unwrap().parse().unwrap()
    }
}

/// Added on the page of files, a file is not on the graph: it has no place, and says so to every version.
#[test]
fn a_file_can_wait_off_the_graph() {
    let o = mine();
    let on = o.add("pose.txt");
    std::fs::write(o.at("attend.txt"), "contenu").unwrap();
    let out = o.change(json!([{ "op": "add_file", "path": o.at("attend.txt"), "aside": true }]));
    let u = out["added"][0].as_str().unwrap();
    let tree = &o.s.project(o.demo.project).unwrap()["tree"];
    assert_eq!(tree["board"][format!("flags-{u}")]["flags"], json!({ "hidden": true, "aside": true }));
    assert_eq!(tree["board"][format!("flags-{u}")]["z"], 0);
    assert!(tree["layout"][u].is_null() && !tree["layout"][on.to_string()].is_null());
    assert!(tree["board"][format!("flags-{on}")].is_null());
    // a card's setting without an order gets one: the Mac needs it
    o.change(json!([{ "op": "board_put", "elements": [{ "id": format!("size-{on}"), "type": "size", "x": 0, "y": 0, "w": 300, "h": 200, "item": on }] }]));
    assert_eq!(o.s.project(o.demo.project).unwrap()["tree"]["board"][format!("size-{on}")]["z"], 0);
}

/// The page plays a video by itself, even at a size where a text is refused.
#[test]
fn a_video_is_read_whole_where_a_text_is_too_big() {
    let o = mine();
    let bytes: Vec<u8> = (0..9u32 << 20).map(|i| (i % 251) as u8).collect();
    for (name, read) in [("film.mp4", true), ("FILM.MKV", true), ("journal.txt", false)] {
        std::fs::write(o.at(name), &bytes).unwrap();
        let out = o.change(json!([{ "op": "add_file", "path": o.at(name), "x": 0, "y": 0 }]));
        let u = out["added"][0].as_str().unwrap().parse().unwrap();
        let got = o.s.content(o.demo.project, u);
        assert_eq!(got.is_ok(), read, "{name}");
        assert!(got.map_or(true, |b| b == bytes), "{name}");
    }
}

#[test]
fn a_file_is_read_opened_and_exported() {
    let o = mine();
    let (p, csv) = (o.demo.project, o.item("versions.csv"));
    let text = o.s.content(p, csv).unwrap();
    assert!(text.starts_with(b"version;date"));
    assert_eq!(o.s.content(p, o.demo.note).unwrap_err().code, "not_found");

    let copy = o.s.copy(p, csv).unwrap();
    assert_eq!((copy.file_name().unwrap().to_str().unwrap(), std::fs::read(&copy).unwrap()), ("versions.csv", text.clone()));

    // over a file that was there
    let to = o.at("sorti.csv");
    std::fs::write(&to, "ancien et plus long que ce qui le remplace, pour voir").unwrap();
    o.s.export(p, csv, &to).unwrap();
    assert_eq!(std::fs::read(&to).unwrap(), text);
    // never over the vault, and nothing half written stays
    let vault = std::fs::read(o.at("Essai.hush"));
    assert!(o.s.export(p, csv, &o.at("Essai.hush")).is_err());
    assert!(o.s.export(p, o.demo.note, &o.at("rien")).is_err());
    if let Ok(v) = vault {
        assert_eq!(std::fs::read(o.at("Essai.hush")).unwrap(), v);
    }
    assert!(!std::fs::read_dir(o.dir.path()).unwrap().flatten().any(|f| f.file_name().to_string_lossy().ends_with(".tmp")));

    // the copy goes when the vault closes
    o.s.close();
    assert!(!copy.exists());
}

#[test]
fn what_could_run_is_not_opened() {
    let o = mine();
    let (exe, page) = (o.add("facture.pdf.exe"), o.add("page.html"));
    for i in [exe, page] {
        assert_eq!(o.s.copy(o.demo.project, i).unwrap_err().code, "may_run");
    }
    assert!(o.s.export(o.demo.project, exe, &o.at("sorti.exe")).is_ok());
    for good in ["https://example.com", "HTTP://example.com:80/a?b=c,d#e", "https://a@example.com/"] {
        assert!(web_address(good).is_ok(), "{good}");
    }
    for bad in ["file:///C:/a.exe", "javascript:alert(1)", "C:\\a.exe", "https://", "https://abc.onion/", "https://abc.onion:80", "http://localhost", "https://example.com/a b", "https://example.com/\"x", "ms-settings:a"] {
        assert!(web_address(bad).is_err(), "{bad}");
    }
}

#[test]
fn the_trash_gives_back_and_folders_take_files() {
    let o = mine();
    let out = o.change(json!([{ "op": "delete", "item": o.demo.note }]));
    assert_eq!((out["trash"].as_array().unwrap().len(), &out["trash"][0]["uuid"]), (1, &json!(o.demo.note)));
    let out = o.change(json!([{ "op": "undelete", "item": o.demo.note }]));
    assert!(out["trash"].as_array().unwrap().is_empty());
    assert_eq!(o.item("À vérifier"), o.demo.note);

    let folder = o.item("Captures");
    std::fs::write(o.at("dedans.txt"), "x").unwrap();
    let out = o.change(json!([{ "op": "add_file", "path": o.at("dedans.txt"), "folder": folder }]));
    let inside = out["items"].as_array().unwrap().iter().filter(|i| i["folder"] == json!(folder)).count();
    assert_eq!(inside, 2);
    assert!(out["tree"]["layout"].get(out["added"][0].as_str().unwrap()).is_none());
}

#[test]
fn a_project_is_renamed_and_deleted() {
    let o = mine();
    let l = o.s.rename_project(o.demo.project, "Autre nom").unwrap();
    assert!(l["projects"].as_array().unwrap().iter().any(|p| p["title"] == "Autre nom" && p["copy"] == false));
    let l = o.s.delete_project(o.demo.project).unwrap();
    assert_eq!((l["projects"].as_array().unwrap().len(), o.s.unsaved()), (1, false));
    assert_eq!(o.s.delete_project(o.demo.project).unwrap_err().code, "not_found");
}

#[test]
fn someone_else_s_project_is_not_renamed() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("Essai.hush");
    let demo = demo::make(&path, true);
    let device = Device::memory();
    device.create_account("hibou").unwrap();
    let s = Session::new(device);
    s.open(path.to_str().unwrap(), Some(demo::PASSWORD.into()), None, None).unwrap();
    assert!(s.rename_project(demo.project, "x").is_err());
    assert_eq!(s.project(demo.project).unwrap()["tree"]["title"], "originels");
}

#[test]
fn a_backup_and_a_share_made_here_open_elsewhere() {
    let o = mine();
    let fast = KdfParams::insecure_fast;
    let (b, sh) = (o.at("s.hush"), o.at("p.hush"));
    assert!(o.s.back_up(&[], &b, PHRASE, fast()).is_err(), "none is not all");
    assert!(o.s.back_up(&[o.demo.project], &b, "abc", fast()).is_err());
    assert!(o.s.back_up(&[o.demo.project], &o.at("Essai.hush"), PHRASE, fast()).is_err());
    o.s.back_up(&[o.demo.project], &b, PHRASE, fast()).unwrap();
    let code = o.s.share(&[o.demo.project], &sh, fast()).unwrap();

    let other = Session::new(Device::memory());
    other.create_account("hibou").unwrap();
    other.create(&o.at("autre.hush"), "Autre", Some("x".into()), fast()).unwrap();
    let look = |f: &str, s: &str| other.look_into(f, s).unwrap()[0].clone();
    let (mine, given) = (look(&b, PHRASE), look(&sh, &code));
    assert_eq!((&mine["member"], &mine["backup"], &given["member"], &given["backup"]), (&json!(true), &json!(true), &json!(false), &json!(false)));
}
