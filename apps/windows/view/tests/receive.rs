//! Taking projects from a backup or a share, and bringing the work back to where they came from.
mod demo;

use hush_view::{Device, KdfParams, Session};
use serde_json::{json, Value};

const PW: &str = "mot de passe du PC";

/// The Mac's vault and its files, and a PC with an account and an empty vault.
struct Two {
    dir: tempfile::TempDir,
    mac: Session,
    pc: Session,
    device: Device,
    demo: demo::Demo,
    backup: String,
    share: String,
    code: String,
}

fn two() -> Two {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("Essai.hush");
    let theirs = Device::memory();
    let demo = demo::make_on(&path, true, theirs.clone());
    let (backup, share, code) = demo::files(&path, theirs.clone());
    let mac = Session::new(theirs);
    mac.open(path.to_str().unwrap(), Some(demo::PASSWORD.into()), None, None).unwrap();
    let device = Device::memory();
    let pc = Session::new(device.clone());
    pc.create_account("hibou").unwrap();
    let t = Two { dir, mac, pc, device, demo, backup, share, code };
    t.pc.create(&t.pc_path(), "PC", Some(PW.into()), KdfParams::insecure_fast()).unwrap();
    t
}

impl Two {
    fn pc_path(&self) -> String {
        self.dir.path().join("PC.hush").to_str().unwrap().into()
    }
}

fn all(offers: &Value) -> Vec<hush_view::Pick> {
    let l = offers.as_array().unwrap().iter().map(|o| json!({ "investigation": o["investigation"], "update": o["copies"].get(0).map(|c| &c["investigation"]) }));
    serde_json::from_value(l.collect()).unwrap()
}

#[test]
fn a_backup_from_the_mac_is_changed_here_and_the_work_goes_back() {
    let t = two();
    let p = t.demo.project;
    assert_eq!(t.pc.look_into(&t.backup, "autre").unwrap_err().code, "bad_credentials");
    let offers = t.pc.look_into(&t.backup, demo::BACKUP).unwrap();
    assert_eq!(offers.as_array().unwrap().len(), 2);
    assert!(offers.as_array().unwrap().iter().all(|o| o["member"] == true && o["backup"] == true && o["known"] == false));
    assert!(t.pc.projects().unwrap()["projects"].as_array().unwrap().is_empty(), "looking takes nothing");

    // only the one chosen
    let picks = serde_json::from_value(json!([{ "investigation": p, "update": null }])).unwrap();
    let got = t.pc.receive(&t.backup, demo::BACKUP, picks).unwrap();
    assert_eq!((got.as_array().unwrap().len(), &got[0]["restored"], &got[0]["role"], &got[0]["outcome"]), (1, &json!(true), &json!("owner"), &json!("new")));

    // it can be written in, also after another start of the app, and its pictures are there
    t.pc.close();
    let pc = Session::new(t.device.clone());
    pc.open(&t.pc_path(), Some(PW.into()), None, None).unwrap();
    let before = pc.project(p).unwrap();
    assert_eq!((&before["writable"], before["items"].as_array().unwrap().len()), (&json!(true), t.mac.project(p).unwrap()["items"].as_array().unwrap().len()));
    assert!(!pc.picture(p, t.demo.image).unwrap().is_empty());
    let out = pc.change(p, serde_json::from_value(json!([{ "op": "update", "item": t.demo.note, "patch": { "title": "fait sur le PC" } }])).unwrap()).unwrap();
    assert_eq!((&out["failed"], &out["unsaved"]), (&Value::Null, &json!(false)));
    pc.close();

    // meanwhile the Mac did something else; the PC's vault given to it brings both together
    t.mac.change(p, serde_json::from_value(json!([{ "op": "move", "item": t.demo.image, "x": 5, "y": 6 }])).unwrap()).unwrap();
    let offers = t.mac.look_into(&t.pc_path(), PW).unwrap();
    assert_eq!((&offers[0]["member"], &offers[0]["known"]), (&json!(true), &json!(true)));
    let got = t.mac.receive(&t.pc_path(), PW, all(&offers)).unwrap();
    assert_eq!((&got[0]["outcome"], &got[0]["conflicts"], &got[0]["copy"]), (&json!("merged"), &json!(0), &json!(false)));
    let now = t.mac.project(p).unwrap();
    assert!(now["items"].as_array().unwrap().iter().any(|i| i["title"] == "fait sur le PC"));
    assert_eq!(now["writable"], true);
}

#[test]
fn a_share_makes_a_copy_that_can_be_updated() {
    let t = two();
    let offers = t.pc.look_into(&t.share, &t.code.to_lowercase()).unwrap();
    assert!(offers.as_array().unwrap().iter().all(|o| o["member"] == false && o["copies"] == json!([])));
    let got = t.pc.receive(&t.share, &t.code, all(&offers)).unwrap();
    assert!(got.as_array().unwrap().iter().all(|r| r["copy"] == true && r["restored"] == false));
    // the same file again finds the copies, and updates them rather than making others
    let offers = t.pc.look_into(&t.share, &t.code).unwrap();
    assert!(offers.as_array().unwrap().iter().all(|o| o["copies"].as_array().unwrap().len() == 1));
    t.pc.receive(&t.share, &t.code, all(&offers)).unwrap();
    assert_eq!(t.pc.projects().unwrap()["projects"].as_array().unwrap().len(), 2);
}

#[test]
fn nothing_is_taken_without_an_account_or_a_vault() {
    let t = two();
    let s = Session::new(Device::memory());
    assert_eq!(s.look_into(&t.backup, demo::BACKUP).unwrap_err().code, "no_account");
    s.create_account("chouette").unwrap();
    assert_eq!(s.look_into(&t.backup, demo::BACKUP).unwrap_err().code, "closed");
    // nor is a backup opened as a vault
    assert_eq!(s.open(&t.backup, Some(demo::BACKUP.into()), None, None).unwrap_err().code, "not_a_vault");
}
