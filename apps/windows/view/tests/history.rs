//! Looking at the versions of a project, going back to one, and choosing when two people changed the same thing.
mod demo;

use hush_view::{Device, Session};
use serde_json::{json, Value};

struct Open {
    _dir: tempfile::TempDir,
    path: std::path::PathBuf,
    demo: demo::Demo,
    device: Device,
    s: Session,
}

fn mine() -> Open {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("Essai.hush");
    let device = Device::memory();
    let demo = demo::make_on(&path, true, device.clone());
    let s = Session::new(device.clone());
    s.open(path.to_str().unwrap(), Some(demo::PASSWORD.into()), None, None).unwrap();
    Open { _dir: dir, path, demo, device, s }
}

impl Open {
    fn change(&self, v: Value) -> Value {
        self.s.change(self.demo.project, serde_json::from_value(v).unwrap()).unwrap()
    }
    fn title(&self, p: &Value) -> Value {
        p["items"].as_array().unwrap().iter().find(|i| i["uuid"] == json!(self.demo.note)).unwrap()["title"].clone()
    }
}

#[test]
fn a_version_is_named_compared_and_brought_back() {
    let o = mine();
    let (p, note) = (o.demo.project, o.demo.note);
    let first = o.s.project(p).unwrap()["head"].as_str().unwrap().to_string();
    let out = o.change(json!([{ "op": "update", "item": note, "patch": { "title": "changé" } }]));
    let list = o.s.history(p).unwrap();
    assert_eq!((&out["versions"], &list[0]["id"], &list[1]["id"]), (&json!(list.as_array().unwrap().len()), &out["head"], &json!(first)));
    assert_eq!((&list[0]["trust"], &list[0]["author"], list[0]["fingerprint"].as_str().unwrap().len()), (&json!("verified"), &json!("renard"), 4));

    let d = o.s.diff(p, &first).unwrap();
    assert_eq!((d["changed"].as_array().unwrap().len(), &d["changed"][0]["after"]["title"], d["added"].as_array().unwrap().len()), (1, &json!("changé"), 0));
    let card = o.s.item_history(p, note).unwrap();
    assert_eq!((&card[0]["title"], &card[1]["title"]), (&json!("changé"), &json!("À vérifier")));

    // the name goes on the version that was asked for, not on the last one, and stays in the file
    let out = o.change(json!([{ "op": "tag", "name": " rapport ", "version": first }]));
    assert_eq!((&out["failed"], &out["tags"], &out["head"]), (&Value::Null, &json!({ "rapport": first }), &list[0]["id"]));
    let out = o.change(json!([{ "op": "restore", "version": first }]));
    assert_eq!((o.title(&out), &out["versions"]), (json!("À vérifier"), &json!(list.as_array().unwrap().len() + 1)));
    o.s.close();
    let s = Session::new(o.device.clone());
    s.open(o.path.to_str().unwrap(), Some(demo::PASSWORD.into()), None, None).unwrap();
    assert_eq!(s.project(p).unwrap()["tags"], json!({ "rapport": first }));

    for bad in [json!([{ "op": "tag", "name": " ", "version": first }]), json!([{ "op": "tag", "name": "x", "version": "zz" }])] {
        assert!(!s.change(p, serde_json::from_value(bad).unwrap()).unwrap()["failed"].is_null());
    }
    assert_eq!(s.diff(p, "zz").unwrap_err().code, "invalid");
}

#[test]
fn a_conflict_shows_both_sides_and_waits_for_a_choice() {
    for theirs in [true, false] {
        let o = mine();
        demo::clash(&o.s, &o.path, &o.demo);
        let (p, note) = (o.demo.project, o.demo.note);
        let now = o.s.project(p).unwrap();
        let c = &now["conflicts"][0];
        assert_eq!((&c["item"], &c["author"], &c["ours"]["title"], &c["theirs"]["title"]), (&json!(note), &json!("hibou"), &json!("À vérifier encore"), &json!("Vérifié par hibou")));
        assert!(c["fields"].as_array().unwrap().contains(&json!("title")));
        assert_eq!(o.title(&now), "À vérifier encore", "ours until someone chooses");
        let out = o.change(json!([{ "op": "resolve", "item": note, "theirs": theirs }]));
        assert_eq!((&out["failed"], &out["conflicts"]), (&Value::Null, &json!([])));
        assert_eq!(o.title(&out), if theirs { "Vérifié par hibou" } else { "À vérifier encore" });
    }
}

#[test]
fn reading_is_enough_to_see_the_history_but_not_to_go_back() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("Essai.hush");
    let demo = demo::make(&path, true);
    let device = Device::memory();
    let s = Session::new(device);
    s.create_account("inconnu").unwrap();
    s.open(path.to_str().unwrap(), Some(demo::PASSWORD.into()), None, None).unwrap();
    let list = s.history(demo.project).unwrap();
    let first = list[list.as_array().unwrap().len() - 1]["id"].clone();
    assert!(s.diff(demo.project, first.as_str().unwrap()).is_ok());
    for step in [json!({ "op": "restore", "version": first }), json!({ "op": "tag", "name": "x", "version": first })] {
        assert_eq!(s.change(demo.project, serde_json::from_value(json!([step])).unwrap()).unwrap_err().code, "refused");
    }
}

#[test]
fn a_name_for_one_project_only() {
    let o = mine();
    let p = o.demo.project;
    assert_eq!(o.s.set_name_here(p, "loutre").unwrap()["name"], "loutre");
    assert_eq!((&o.s.project(p).unwrap()["me"]["name"], &o.s.account().unwrap()["name"]), (&json!("loutre"), &json!("renard")));
    o.change(json!([{ "op": "update", "item": o.demo.note, "patch": { "title": "signé autrement" } }]));
    assert_eq!(o.s.history(p).unwrap()[0]["author"], "loutre");
    assert_eq!(o.s.set_name_here(p, "").unwrap()["name"], "renard");
}

#[test]
fn a_value_says_what_it_was_before() {
    let o = mine();
    let (p, note) = (o.demo.project, o.demo.note);
    let set = |v: &str| o.change(json!([{ "op": "update", "item": note, "patch": { "fields": [{ "name": "Ville", "value": v }] } }]));
    let before = |n: Option<&str>| o.s.value_history(p, note, n.map(Into::into)).unwrap();
    assert_eq!(before(Some("Ville")), Value::Null);
    set("Lyon");
    assert_eq!((&before(Some("Ville"))["before"], &before(Some("Ville"))["author"]), (&Value::Null, &json!("renard")));
    set("Paris");
    // another change of the card since then is not one of this value
    o.change(json!([{ "op": "update", "item": note, "patch": { "title": "changé" } }]));
    let last = before(Some("Ville"));
    assert_eq!((&last["before"], last["fingerprint"].as_str().unwrap().len()), (&json!("Lyon"), 4));
    assert_eq!(before(None), Value::Null);
    o.change(json!([{ "op": "update", "item": note, "patch": { "url": "https://a.example" } }]));
    o.change(json!([{ "op": "update", "item": note, "patch": { "url": null } }]));
    assert_eq!(before(None)["before"], json!("https://a.example"));
}

/// A drawing is one element of the board: put, changed and taken off, and undone like the rest.
#[test]
fn drawings_are_kept_changed_and_removed() {
    let o = mine();
    let mark = |x: f64| json!({ "id": "m1", "type": "ink", "x": x, "y": 2.5, "w": 10.0, "h": 4.0, "points": [[0.0, 0.0], [10.0, 4.0]], "z": 5.0 });
    let out = o.change(json!([{ "op": "board_put", "elements": [mark(1.0)] }]));
    let first = out["head"].clone();
    assert_eq!(out["tree"]["board"]["m1"], mark(1.0));
    let out = o.change(json!([{ "op": "board_put", "elements": [mark(9.0)] }]));
    assert_eq!(out["tree"]["board"]["m1"]["x"], json!(9.0));
    assert!(o.change(json!([{ "op": "board_remove", "ids": ["m1"] }]))["tree"]["board"]["m1"].is_null());
    assert_eq!(o.change(json!([{ "op": "restore", "version": first }]))["tree"]["board"]["m1"], mark(1.0));
}
