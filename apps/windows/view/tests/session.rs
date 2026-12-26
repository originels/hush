mod demo;

use hush_core::Device;
use hush_view::Session;

fn open(encrypted: bool) -> (tempfile::TempDir, String, demo::Demo) {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("Essai.hush");
    let d = demo::make(&path, encrypted);
    (dir, path.to_str().unwrap().into(), d)
}

#[test]
fn shows_a_project_and_leaves_the_file_as_it_was() {
    let (dir, path, d) = open(true);
    let before = std::fs::read(&path).unwrap();
    let s = Session::new(Device::memory());

    let info = Session::info(&path).unwrap();
    assert_eq!(info["name"], "Essai");
    assert_eq!(info["header"]["encrypted"], true);

    let v = s.open(&path, Some(demo::PASSWORD.into()), None, None).unwrap();
    assert_eq!(v["name"], "Mes projets");
    assert_eq!(v["projects"].as_array().unwrap().len(), 2);
    let mine = v["projects"].as_array().unwrap().iter().find(|p| p["title"] == "originels").unwrap();
    assert_eq!(mine["overview"]["items"].as_array().unwrap().len(), 10);

    let p = s.project(d.project).unwrap();
    assert_eq!(p["items"].as_array().unwrap().len(), 10);
    assert_eq!(p["tree"]["links"].as_array().unwrap().len(), 5);
    assert!(s.picture(d.project, d.image).unwrap().starts_with(b"<svg"));
    s.close();

    assert_eq!(std::fs::read(&path).unwrap(), before, "showing a vault must not change it");
    assert_eq!(std::fs::read_dir(dir.path()).unwrap().count(), 1, "nothing is left beside it");
}

#[test]
fn says_what_is_wrong() {
    let (dir, path, d) = open(true);
    let s = Session::new(Device::memory());
    assert_eq!(s.open(&path, Some("autre".into()), None, None).unwrap_err().code, "bad_credentials");
    assert_eq!(s.open(&path, None, None, None).unwrap_err().code, "bad_credentials");
    assert_eq!(s.project(d.project).unwrap_err().code, "closed");
    let other = dir.path().join("photo.hush");
    std::fs::write(&other, b"pas un coffre").unwrap();
    assert_eq!(Session::info(other.to_str().unwrap()).unwrap_err().code, "not_a_hush");
}

#[test]
fn only_images_have_a_picture() {
    let (_dir, path, d) = open(false);
    let s = Session::new(Device::memory());
    s.open(&path, None, None, None).unwrap();
    assert_eq!(s.picture(d.project, d.note).unwrap_err().code, "not_found");
}

#[test]
fn the_same_vault_opens_again_and_is_let_go_when_closed() {
    let (_dir, path, _) = open(false);
    let s = Session::new(Device::memory());
    s.open(&path, None, None, None).unwrap();
    s.open(&path, None, None, None).unwrap();
    // held while it is on screen
    assert_eq!(Session::new(Device::memory()).open(&path, None, None, None).unwrap_err().code, "locked");
    s.close();
    Session::new(Device::memory()).open(&path, None, None, None).unwrap();
}

#[test]
fn a_share_is_not_a_vault() {
    use hush_core::{KdfParams, Unlock, Vault};
    let (dir, path, d) = open(false);
    let share = dir.path().join("partage.hush");
    let mut v = Vault::open_on(path.as_ref(), Unlock::None, "", Device::memory()).unwrap();
    v.share(d.project, &share, KdfParams::insecure_fast()).unwrap();
    assert_eq!(Session::new(Device::memory()).open(share.to_str().unwrap(), Some("x".into()), None, None).unwrap_err().code, "not_a_vault");
}

#[test]
fn a_vault_may_be_plain_and_changes_name() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("Clair.hush");
    let device = Device::memory();
    let s = Session::new(device.clone());
    s.create_account("renard").unwrap();
    let v = s.create(path.to_str().unwrap(), "Clair", None, hush_view::KdfParams::insecure_fast()).unwrap();
    assert_eq!(v["encrypted"], false);
    assert_eq!(s.rename_vault(" Autre ").unwrap()["name"], "Autre");
    assert!(s.rename_vault("  ").is_err());
    s.close();
    assert_eq!(s.open(path.to_str().unwrap(), None, None, None).unwrap()["name"], "Autre");
    // it takes a password later on
    let (path, new, fast) = (path.to_str().unwrap(), "une phrase bien assez longue pour tenir", hush_view::KdfParams::insecure_fast);
    let project = s.create_project("Loutres").unwrap();
    assert!(s.change_password("court".into(), fast()).is_err());
    assert_eq!(s.change_password(new.into(), fast()).unwrap()["encrypted"], true);
    s.project(project).unwrap();
    s.close();
    assert_eq!(s.open(path, None, None, None).unwrap_err().code, "bad_credentials");
    let v = s.open(path, Some(new.into()), None, None).unwrap();
    assert_eq!((&v["name"], &v["projects"][0]["title"]), (&serde_json::json!("Autre"), &serde_json::json!("Loutres")));
}

#[test]
fn the_password_changes_and_the_recovery_code_opens() {
    use hush_core::{Credentials, Unlock, Vault};
    let (_dir, path, _) = open(true);
    let mut v = Vault::open_on(path.as_ref(), Unlock::Credentials(Credentials::password(demo::PASSWORD)), "", Device::memory()).unwrap();
    let pieces = v.create_recovery(2, 3).unwrap();
    drop(v);
    let s = Session::new(Device::memory());
    s.open(&path, None, None, Some(pieces[1..].to_vec())).unwrap();
    assert!(s.change_password("court".into(), hush_view::KdfParams::insecure_fast()).is_err());
    let new = "sept girafes traversent lentement un pont rouge";
    s.change_password(new.into(), hush_view::KdfParams::insecure_fast()).unwrap();
    s.close();
    assert_eq!(s.open(&path, Some(demo::PASSWORD.into()), None, None).unwrap_err().code, "bad_credentials");
    s.open(&path, Some(new.into()), None, None).unwrap();
}

#[test]
fn the_account_has_a_name_and_a_photo() {
    let (_dir, path, _) = open(true);
    let s = Session::new(Device::memory());
    s.create_account("renard").unwrap();
    s.open(&path, Some(demo::PASSWORD.into()), None, None).unwrap();
    let key = s.account().unwrap()["key"].clone();
    let now = s.set_name("loutre").unwrap();
    assert_eq!((&now["name"], &now["key"]), (&serde_json::json!("loutre"), &key));
    assert!(s.set_photo(b"<svg>").is_err());
    s.set_photo(&[0xFF, 0xD8, 0xFF, 1]).unwrap();
    assert_eq!(s.photo().unwrap(), [0xFF, 0xD8, 0xFF, 1]);
    assert_eq!(s.share_photo(false).unwrap()["photo_shared"], false);
    s.set_photo(&[]).unwrap();
    assert!(s.photo().unwrap().is_empty());
}
