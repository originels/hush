//! Who is in a project, letting others in, and sending changes by hand. Tor itself is not started here.
mod demo;

use std::path::{Path, PathBuf};
use std::sync::Mutex;

use hush_core::{Ask, Credentials, Door, LinkOptions, NewItem, Role, Unlock, Vault};
use hush_view::{Device, Session};
use serde_json::{json, Value};
use uuid::Uuid;

struct Open {
    _dir: tempfile::TempDir,
    path: PathBuf,
    inv: Uuid,
    device: Device,
    s: Session,
}

fn shared() -> Open {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("Essai.hush");
    let device = Device::memory();
    let inv = demo::make_on(&path, true, device.clone()).project;
    demo::people(&path, device.clone(), inv);
    let s = Session::new(device.clone());
    let o = Open { _dir: dir, path, inv, device, s };
    o.enter();
    o
}

fn vault(path: &Path, device: Device) -> Mutex<Vault> {
    Mutex::new(Vault::open_on(path, Unlock::Credentials(Credentials::password(demo::PASSWORD)), "", device).unwrap())
}

impl Open {
    fn enter(&self) {
        self.s.open(self.path.to_str().unwrap(), Some(demo::PASSWORD.into()), None, None).unwrap();
    }
    fn decide(&self, what: Value) -> Value {
        self.s.decide(self.inv, serde_json::from_value(what.clone()).unwrap()).unwrap_or_else(|e| panic!("{what}: {}", e.message))
    }
    fn manual(&self, what: Value) -> Value {
        self.s.manual(self.inv, serde_json::from_value(what).unwrap()).unwrap()
    }
    /// The file, while the app has let it go.
    fn aside<T>(&self, f: impl FnOnce(&Mutex<Vault>) -> T) -> T {
        self.s.close();
        let v = vault(&self.path, self.device.clone());
        let out = f(&v);
        v.lock().unwrap().save().unwrap();
        drop(v);
        self.enter();
        out
    }
}

fn who<'a>(page: &'a Value, name: &str) -> &'a Value {
    page["view"]["members"].as_array().unwrap().iter().find(|m| m["name"] == name).unwrap_or(&Value::Null)
}

#[test]
fn members_are_let_in_changed_and_sent_away() {
    let o = shared();
    let page = o.s.members(o.inv).unwrap();
    assert_eq!((&page["view"]["my_role"], &who(&page, "hibou")["role"], &who(&page, "loutre")["role"]), (&json!("owner"), &json!("writer"), &json!("reader")));
    assert_eq!((page["requests"][0]["name"].as_str(), page["requests"][0]["fingerprint"].as_str().map(str::len), page["reachable"].as_array().unwrap().len()), (Some("sol"), Some(4), 3));

    let r = &page["requests"][0];
    let page = o.decide(json!({ "op": "accept", "link": r["link"], "key": r["key"] }));
    assert_eq!((page["requests"].as_array().unwrap().len(), &who(&page, "sol")["role"]), (0, &json!("writer")));

    let hibou = who(&page, "hibou")["key"].clone();
    let page = o.decide(json!({ "op": "set_role", "key": hibou, "role": "admin" }));
    assert_eq!(who(&page, "hibou")["role"], "admin");
    let page = o.decide(json!({ "op": "set_two_admins", "on": true }));
    assert_eq!(page["view"]["two_admins"], true);
    let page = o.decide(json!({ "op": "set_successor", "key": hibou, "days": 90 }));
    assert_eq!((&page["view"]["successor"]["name"], &page["view"]["successor"]["days"]), (&json!("hibou"), &json!(90)));
    let page = o.decide(json!({ "op": "set_successor", "key": null, "days": 90 }));
    assert!(page["view"]["successor"].is_null());
    let page = o.decide(json!({ "op": "exclude", "key": who(&page, "loutre")["key"] }));
    assert_eq!(who(&page, "loutre")["status"], "excluded");
    let link = page["links"].as_array().unwrap().iter().find(|l| l["name"] == "Sur le salon").unwrap()["id"].clone();
    let page = o.decide(json!({ "op": "revoke_link", "id": link }));
    assert_eq!(page["links"].as_array().unwrap().iter().find(|l| l["id"] == link).unwrap()["revoked"], true);

    // given away: the new owner decides, and what one may no longer do is refused
    let page = o.decide(json!({ "op": "transfer", "key": hibou }));
    assert_eq!((&page["view"]["my_role"], &who(&page, "hibou")["role"]), (&json!("admin"), &json!("owner")));
    let refused = o.s.decide(o.inv, serde_json::from_value(json!({ "op": "set_two_admins", "on": false })).unwrap()).unwrap_err();
    assert_eq!(refused.code, "refused");
    let page = o.decide(json!({ "op": "leave" }));
    assert!(page["view"]["my_role"].is_null());
    // all of it is in the file, signed
    o.s.close();
    o.enter();
    let page = o.s.members(o.inv).unwrap();
    assert_eq!((page["decisions"][0]["act"].clone(), page["decisions"].as_array().unwrap().iter().all(|d| d["state"] == "applied")), (json!({ "op": "leave" }), true));
    assert_eq!(o.s.project(o.inv).unwrap()["writable"], false);
}

#[test]
fn changes_are_sent_and_taken_in_by_hand() {
    let o = shared();
    assert_eq!(o.s.project(o.inv).unwrap()["manual"]["manual"], false);
    let p = o.manual(json!({ "op": "set", "on": true }));
    assert_eq!((&p["manual"]["manual"], &p["manual"]["pending"]), (&json!(true), &json!(0)));
    let p = o.s.change(o.inv, serde_json::from_value(json!([{ "op": "add", "kind": "text", "x": 0, "y": 0, "patch": { "title": "Brouillon" } }])).unwrap()).unwrap();
    assert!(p["failed"].is_null(), "{p}");
    assert!(p["manual"]["pending"].as_u64().unwrap() > 0);
    assert!(o.s.manual(o.inv, serde_json::from_value(json!({ "op": "validate", "message": " " })).unwrap()).is_err());
    let p = o.manual(json!({ "op": "validate", "message": "Une note" }));
    assert_eq!((&p["manual"]["pending"], &p["manual"]["to_send"][0]["message"]), (&json!(0), &json!("Une note")));

    // a member asks: nothing before it is sent, then the note
    let other = demo::visitor(&o.path.with_file_name("renarde.hush"), "renarde");
    let door = Door::Investigation(o.inv);
    let titles = |v: &Mutex<Vault>| v.lock().unwrap().items(o.inv).unwrap().into_iter().map(|i| i.title).collect::<Vec<_>>();
    o.aside(|v| {
        let ask = demo::invitation(v, o.inv, LinkOptions { role: Role::Writer, ..Default::default() });
        demo::meet(&other, v, ask, door).unwrap();
    });
    assert!(!titles(&other).contains(&"Brouillon".into()));
    let p = o.manual(json!({ "op": "publish" }));
    assert_eq!(p["manual"]["to_send"], json!([]));
    other.lock().unwrap().add_item(o.inv, NewItem::text("De loin", "")).unwrap();
    o.aside(|v| demo::meet(&other, v, Ask::Investigation(o.inv), door).unwrap());
    assert!(titles(&other).contains(&"Brouillon".into()));

    // undoing would take away what came since: it is refused
    let old = o.s.history(o.inv).unwrap()[1]["id"].clone();
    let p = o.s.change(o.inv, serde_json::from_value(json!([{ "op": "restore", "version": old, "from": old }])).unwrap()).unwrap();
    assert_eq!(p["failed"]["code"], "moved");

    // what they sent waits to be taken in
    let has = |p: &Value| p["items"].as_array().unwrap().iter().any(|i| i["title"] == "De loin");
    let p = o.s.project(o.inv).unwrap();
    assert_eq!((has(&p), p["manual"]["incoming"].as_array().unwrap().len()), (false, 1));
    let p = o.manual(json!({ "op": "accept" }));
    assert_eq!((has(&p), &p["manual"]["incoming"], &p["came"]), (true, &json!([]), &json!(0)));
    assert_eq!(o.manual(json!({ "op": "set", "on": false }))["manual"]["manual"], false);
}

#[test]
fn without_tor_the_state_is_still_known() {
    let o = shared();
    let i = o.s.sync_info(Some(o.inv)).unwrap();
    assert_eq!((&i["enabled"], &i["tor"]["state"], &i["door"]["requests"][0]["name"], &i["latency"]), (&json!(true), &json!("off"), &json!("sol"), &Value::Null));
    assert!(o.s.sync_info(None).unwrap()["door"].is_null());
    assert_eq!(o.s.sync(o.inv).unwrap_err().code, "network");
    assert!(o.s.join("pas un code", None).is_err());
    o.s.close();
    assert_eq!(o.s.sync_info(None).unwrap_err().code, "closed");
}
