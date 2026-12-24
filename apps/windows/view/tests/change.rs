//! Changing a project, and finding it changed when the vault opens again.
mod demo;

use hush_view::{Device, KdfParams, Session, Step};
use serde_json::{json, Value};
use uuid::Uuid;

struct Open {
    _dir: tempfile::TempDir,
    path: String,
    demo: demo::Demo,
    device: Device,
    s: Session,
}

fn mine() -> Open {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("Essai.hush");
    let device = Device::memory();
    let demo = demo::make_on(&path, true, device.clone());
    let path = path.to_str().unwrap().to_string();
    let s = Session::new(device.clone());
    s.open(&path, Some(demo::PASSWORD.into()), None, None).unwrap();
    Open { _dir: dir, path, demo, device, s }
}

fn steps(v: Value) -> Vec<Step> {
    serde_json::from_value(v).unwrap()
}

impl Open {
    fn change(&self, v: Value) -> Value {
        let out = self.s.change(self.demo.project, steps(v)).unwrap();
        assert_eq!((&out["failed"], &out["unsaved"]), (&Value::Null, &json!(false)));
        out
    }

    /// As another start of the app reads it.
    fn again(&self) -> Value {
        self.s.close();
        let s = Session::new(self.device.clone());
        s.open(&self.path, Some(demo::PASSWORD.into()), None, None).unwrap();
        s.project(self.demo.project).unwrap()
    }
}

fn card<'a>(p: &'a Value, id: &str) -> &'a Value {
    p["items"].as_array().unwrap().iter().find(|i| i["uuid"] == id).unwrap()
}

#[test]
fn a_card_is_added_moved_filled_linked_and_kept() {
    let o = mine();
    let note = o.demo.note.to_string();
    let out = o.change(json!([{ "op": "add", "kind": "entity", "x": 10, "y": 20, "from": note, "patch": {
        "title": "hibou", "entity_type": "pseudo", "text": "vu hier", "source": "forum", "tags": ["a", "b"], "url": "https://example.com", "url_at": 1,
        "fields": [{ "name": "GitHub", "value": "@hibou" }, { "name": "Ville", "value": "Lyon" }, { "name": "Pays", "value": "" }] } }]));
    let new = out["added"][0].as_str().unwrap().to_string();
    o.change(json!([{ "op": "move", "item": new, "x": -300.4, "y": 44 }]));
    o.change(json!([{ "op": "relabel", "from": note, "to": new, "label": "parle de" }]));
    o.change(json!([{ "op": "reverse", "from": note, "to": new }]));
    o.change(json!([{ "op": "update", "item": new, "patch": { "title": "hibou gris", "text": null, "color": "red" } }]));

    let p = o.again();
    let c = card(&p, &new);
    assert_eq!((&c["title"], &c["color"], &c["entity_type"], &c["source"]), (&json!("hibou gris"), &json!("red"), &json!("pseudo"), &json!("forum")));
    assert!(c.get("text").is_none_or(Value::is_null));
    // what was not sent stays
    assert_eq!((c["fields"].as_array().unwrap().len(), &c["fields"][1]["value"], &c["url_at"]), (2, &json!("Lyon"), &json!(1)));
    assert_eq!((&p["tree"]["layout"][&new]["x"], &p["tree"]["layout"][&new]["y"]), (&json!(-300.0), &json!(44.0)));
    let l = p["tree"]["links"].as_array().unwrap().iter().find(|l| l["from"] == new.as_str()).unwrap();
    assert_eq!((&l["to"], &l["label"]), (&json!(note), &json!("parle de")));
}

#[test]
fn removing_a_card_or_a_link_can_be_undone() {
    let o = mine();
    let start = o.s.project(o.demo.project).unwrap();
    let l = &start["tree"]["links"][0];
    let out = o.change(json!([{ "op": "unlink", "from": l["from"], "to": l["to"] }, { "op": "delete", "item": o.demo.image }]));
    assert_eq!((out["items"].as_array().unwrap().len(), out["tree"]["links"].as_array().unwrap().len()), (9, 4));
    assert_ne!(out["head"], start["head"]);
    let back = o.change(json!([{ "op": "restore", "version": start["head"] }]));
    assert_eq!((back["items"].as_array().unwrap().len(), back["tree"]["links"].as_array().unwrap().len()), (10, 5));
    assert_eq!(o.again()["items"].as_array().unwrap().len(), 10);
}

#[test]
fn a_file_is_added() {
    let o = mine();
    let out = o.change(json!([{ "op": "add_file", "path": demo::file(&o.path), "x": 0, "y": 0 }]));
    let c = card(&out, out["added"][0].as_str().unwrap());
    assert_eq!((&c["kind"], &c["file"]["name"]), (&json!("file"), &json!("notes.txt")));
}

#[test]
fn what_comes_before_a_failure_is_kept_and_the_failure_is_told() {
    let o = mine();
    let out = o.s.change(o.demo.project, steps(json!([
        { "op": "move", "item": o.demo.note, "x": 7, "y": 8 },
        { "op": "add_file", "path": "/nulle/part.txt", "x": 0, "y": 0 },
        { "op": "delete", "item": o.demo.note },
    ]))).unwrap();
    assert!(out["failed"]["code"].is_string(), "{}", out["failed"]);
    assert_eq!(out["unsaved"], false);
    let p = o.again();
    assert_eq!(p["tree"]["layout"][o.demo.note.to_string()]["x"], 7.0);
}

#[test]
fn someone_else_s_project_is_only_read() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("Essai.hush");
    let d = demo::make(&path, true);
    let before = std::fs::read(&path).unwrap();
    let s = Session::new(Device::memory());
    s.open(path.to_str().unwrap(), Some(demo::PASSWORD.into()), None, None).unwrap();
    let (a, b) = (d.note, d.image);
    // no account: nothing is signed by a made up one
    let all = [json!([{ "op": "move", "item": a, "x": 1, "y": 1 }]), json!([{ "op": "link", "from": a, "to": b }])];
    for x in &all {
        assert_eq!(s.change(d.project, steps(x.clone())).unwrap_err().code, "no_account");
    }
    assert_eq!(s.account().unwrap(), Value::Null);
    assert_eq!(s.project(d.project).unwrap()["writable"], true);
    assert_eq!(s.create_account("hibou").unwrap()["name"], "hibou");
    assert_eq!(s.project(d.project).unwrap()["writable"], false);
    for x in &all {
        assert_eq!(s.change(d.project, steps(x.clone())).unwrap_err().code, "refused");
    }
    s.close();
    assert_eq!(std::fs::read(&path).unwrap(), before);
}

#[test]
fn a_new_vault_and_a_new_project() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("Neuf.hush");
    let path = path.to_str().unwrap();
    let device = Device::Folder(dir.path().join("comptes"));
    let s = Session::new(device.clone());
    assert_eq!(s.create(path, "Neuf", Some("secret".into()), KdfParams::insecure_fast()).unwrap_err().code, "no_account");
    s.create_account("hibou").unwrap();
    assert!(s.create(path, "Neuf", Some(String::new()), KdfParams::insecure_fast()).is_err());
    assert_eq!(s.create(path, "Neuf", Some("secret".into()), KdfParams::insecure_fast()).unwrap()["encrypted"], true);
    let inv: Uuid = s.create_project("Premier").unwrap();
    s.change(inv, steps(json!([{ "op": "add", "kind": "text", "x": 0, "y": 0, "patch": { "title": "Une note" } }]))).unwrap();
    s.close();
    // the account is found again by another start of the app
    let s = Session::new(device);
    assert_eq!(s.open(path, Some("secret".into()), None, None).unwrap()["projects"][0]["title"], "Premier");
    let p = s.project(inv).unwrap();
    assert_eq!((&p["writable"], &p["items"][0]["title"]), (&json!(true), &json!("Une note")));
}

#[test]
fn a_report_gathers_cards_in_one_note() {
    let o = mine();
    let one = |text: &str| json!([{ "op": "report", "title": "Rapport", "text": text, "x": 0, "y": 0 }]);
    let first = o.change(one("un"));
    let note = first["added"][0].as_str().unwrap().to_string();
    assert!(o.change(one("deux"))["added"].as_array().unwrap().is_empty());
    assert_eq!(card(&o.again(), &note)["text"], "un\n\ndeux");
}

#[test]
fn a_card_is_a_favourite_and_its_changes_are_counted() {
    let o = mine();
    let note = o.demo.note.to_string();
    let before = o.s.project(o.demo.project).unwrap()["edits"][&note].as_u64().unwrap_or(0);
    let out = o.change(json!([{ "op": "update", "item": note, "patch": { "starred": true } }]));
    assert_eq!(card(&out, &note)["starred"], true);
    assert_eq!(out["edits"][&note], before + 1);
    assert_eq!(out["me"]["name"], o.s.account().unwrap()["name"]);
}
