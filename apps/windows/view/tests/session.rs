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

    let v = s.open(&path, Some(demo::PASSWORD.into()), None).unwrap();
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
    assert_eq!(s.open(&path, Some("autre".into()), None).unwrap_err().code, "bad_credentials");
    assert_eq!(s.open(&path, None, None).unwrap_err().code, "bad_credentials");
    assert_eq!(s.project(d.project).unwrap_err().code, "closed");
    let other = dir.path().join("photo.hush");
    std::fs::write(&other, b"pas un coffre").unwrap();
    assert_eq!(Session::info(other.to_str().unwrap()).unwrap_err().code, "not_a_hush");
}

#[test]
fn only_images_have_a_picture() {
    let (_dir, path, d) = open(false);
    let s = Session::new(Device::memory());
    s.open(&path, None, None).unwrap();
    assert_eq!(s.picture(d.project, d.note).unwrap_err().code, "not_found");
}

#[test]
fn the_same_vault_opens_again_and_is_let_go_when_closed() {
    let (_dir, path, _) = open(false);
    let s = Session::new(Device::memory());
    s.open(&path, None, None).unwrap();
    s.open(&path, None, None).unwrap();
    // held while it is on screen
    assert_eq!(Session::new(Device::memory()).open(&path, None, None).unwrap_err().code, "locked");
    s.close();
    Session::new(Device::memory()).open(&path, None, None).unwrap();
}

#[test]
fn a_share_is_not_a_vault() {
    use hush_core::{KdfParams, Unlock, Vault};
    let (dir, path, d) = open(false);
    let share = dir.path().join("partage.hush");
    let mut v = Vault::open_on(path.as_ref(), Unlock::None, "", Device::memory()).unwrap();
    v.share(d.project, &share, KdfParams::insecure_fast()).unwrap();
    assert_eq!(Session::new(Device::memory()).open(share.to_str().unwrap(), Some("x".into()), None).unwrap_err().code, "not_a_vault");
}
