//! Identity, signed versions, members.

use std::path::Path;

use hush_core::*;

fn vault(path: &Path, password: Option<&str>, author: &str) -> Vault {
    Vault::create(
        path,
        CreateOptions {
            name: format!("coffre de {author}"),
            credentials: password.map(Credentials::password),
            kdf: KdfParams::insecure_fast(),
            author: author.into(),
        },
    )
    .unwrap()
}

#[test]
fn the_identity_is_made_once_and_kept() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("a.hush");
    let first = {
        let mut v = vault(&path, Some("pw"), "renard");
        let id = v.identity().unwrap();
        assert_eq!(id.name, "renard");
        assert_eq!(id.fingerprint.len(), 4);
        assert_eq!(id.fingerprint_long.len(), 39, "8 groupes de 4 : {}", id.fingerprint_long);
        id
    };
    // opened under another name: the vault's identity wins
    let mut v = Vault::open(&path, Unlock::Credentials(Credentials::password("pw")), "quelqu'un").unwrap();
    let again = v.identity().unwrap();
    assert_eq!((again.name.as_str(), again.key.as_str()), ("renard", first.key.as_str()));
    assert_eq!(v.author, "renard");

    v.set_identity_name("renard roux").unwrap();
    drop(v);
    let mut v = Vault::open(&path, Unlock::Credentials(Credentials::password("pw")), "x").unwrap();
    let renamed = v.identity().unwrap();
    assert_eq!(renamed.name, "renard roux");
    assert_eq!(renamed.key, first.key, "a new name, the same key");
}

#[test]
fn every_new_version_is_signed() {
    let dir = tempfile::tempdir().unwrap();
    let mut v = vault(&dir.path().join("a.hush"), Some("pw"), "renard");
    let inv = v.create_investigation("Hébergeur").unwrap();
    let d = v.add_item(inv, NewItem::entity("domain", "exemple.com")).unwrap();
    v.save().unwrap();
    v.add_file(inv, "whois.txt", "text/plain", &b"Registrar"[..], None).unwrap();
    v.update_item(inv, d, |i| i.starred = true).unwrap();
    v.save().unwrap();
    v.checkpoint(inv, "premier point").unwrap();
    let key = v.identity_for(inv).unwrap().key;
    let h = v.history(inv).unwrap();
    assert_eq!(h.len(), 4);
    for ver in &h {
        assert_eq!(ver.trust, Trust::Verified, "{} {:?}", ver.id.short(), ver.kind);
        assert_eq!(ver.signer.as_deref(), Some(key.as_str()));
        assert_eq!(ver.author, "renard");
    }
    let tree = v.investigation(inv).unwrap();
    assert_eq!(tree.members.len(), 1);
    assert_eq!(tree.members[0].name, "renard");
}

#[test]
fn signatures_hold_in_every_copy_and_members_add_up() {
    let dir = tempfile::tempdir().unwrap();
    // renard: unencrypted; hibou: encrypted. Objects are re-encoded between them.
    let mut a = vault(&dir.path().join("renard.hush"), None, "renard");
    let inv = a.create_investigation("Hébergeur").unwrap();
    let d = a.add_item(inv, NewItem::entity("domain", "exemple.com")).unwrap();
    a.add_file(inv, "whois.txt", "text/plain", &b"Registrar: Exemple"[..], None).unwrap();
    a.save().unwrap();

    // a copy by file is hibou's own; to write here, hibou has to be let in (with its key there)
    let p1 = dir.path().join("p1.hush");
    let code = a.share(inv, &p1, KdfParams::insecure_fast()).unwrap();
    let mut b = vault(&dir.path().join("hibou.hush"), Some("pw"), "hibou");
    b.receive(&p1, &code).unwrap();
    let hibou = b.identity_for(inv).unwrap().key;
    a.admit_member(inv, &hibou, "hibou", Role::Writer).unwrap();
    let p0 = dir.path().join("p0.hush");
    let code = a.share(inv, &p0, KdfParams::insecure_fast()).unwrap();
    b.receive(&p0, &code).unwrap();
    assert!(b.history(inv).unwrap().iter().all(|v| v.trust == Trust::Verified), "renard's versions check out at hibou's");

    b.update_item(inv, d, |i| i.title = "exemple.com (vérifié)".into()).unwrap();
    b.save().unwrap();
    a.add_item(inv, NewItem::text("note", "pendant ce temps")).unwrap();
    a.save().unwrap();

    let p2 = dir.path().join("p2.hush");
    let code = b.share(inv, &p2, KdfParams::insecure_fast()).unwrap();
    a.receive(&p2, &code).unwrap();
    let h = a.history(inv).unwrap();
    assert!(h.iter().all(|v| v.trust == Trust::Verified));
    let hibou_key = b.identity_for(inv).unwrap().key;
    assert_eq!(h[0].kind, VersionKind::Merge);
    assert_eq!(a.verify(h[0].parents[1]).unwrap(), Trust::Verified, "hibou's version, re-encoded, still checks out");

    let members: Vec<String> = a.investigation(inv).unwrap().members.into_iter().map(|m| m.name).collect();
    assert_eq!(members, vec!["renard".to_string(), "hibou".to_string()]);

    // hibou renames: the member keeps its key and takes the new name on the next change
    b.set_identity_name("hibou grand-duc").unwrap();
    b.add_item(inv, NewItem::text("autre", "x")).unwrap();
    b.save().unwrap();
    let m = b.investigation(inv).unwrap().members;
    assert!(m.iter().any(|x| x.name == "hibou grand-duc" && x.key == hibou_key));
    assert_eq!(m.len(), 2);

    // renard sees the new name once that version arrives, although hibou came in under the old one
    let name = |v: &mut Vault| v.members_view(inv).unwrap().members.into_iter().find(|m| m.key == hibou_key).unwrap().name;
    assert_eq!(name(&mut a), "hibou");
    let p3 = dir.path().join("p3.hush");
    let code = b.share(inv, &p3, KdfParams::insecure_fast()).unwrap();
    a.receive(&p3, &code).unwrap();
    assert_eq!(name(&mut a), "hibou grand-duc");
    // one's own name changes at once
    b.set_persona_name(inv, Some("duc".into())).unwrap();
    assert_eq!(name(&mut b), "duc");
}

#[test]
fn fingerprints_are_short_and_stable() {
    let k = "a".repeat(64);
    assert_eq!(fingerprint(&k), fingerprint(&k));
    assert_eq!(fingerprint(&k).len(), 4);
    assert!(fingerprint(&k).chars().all(|c| c.is_ascii_hexdigit() && !c.is_ascii_lowercase()));
}

#[test]
fn the_photo_is_kept_and_not_in_a_shared_file() {
    let dir = tempfile::tempdir().unwrap();
    let (path, out) = (dir.path().join("a.hush"), dir.path().join("partage.hush"));
    // easy to find in an unencrypted file if it ever left
    let photo: Vec<u8> = (0..4000u32).flat_map(|i| i.wrapping_mul(2654435761).to_le_bytes()).collect();
    let mut v = vault(&path, None, "renard");
    assert!(v.photo().unwrap().is_none());
    v.set_photo(Some(&photo)).unwrap();
    v.set_identity_name("renard roux").unwrap();
    let inv = v.create_investigation("Piste").unwrap();
    drop(v);

    let mut v = Vault::open(&path, Unlock::None, "x").unwrap();
    assert_eq!(v.photo().unwrap().as_deref(), Some(photo.as_slice()), "a new name keeps the photo");
    let code = v.share(inv, &out, KdfParams::insecure_fast()).unwrap();
    let mut got = Vault::open(&out, Unlock::Credentials(Credentials::password(&code)), "hibou").unwrap();
    assert!(got.photo().unwrap().is_none());
    got.identity().ok();
    assert!(got.photo().unwrap().is_none());

    assert!(v.set_photo(Some(&vec![0; 300 << 10])).is_err());
    assert!(v.photo().unwrap().is_some(), "a refused photo leaves the old one");
    v.set_photo(None).unwrap();
    drop(v);
    assert!(Vault::open(&path, Unlock::None, "x").unwrap().photo().unwrap().is_none());
}

#[test]
fn the_handle_follows_the_key_and_cannot_be_forged() {
    let dir = tempfile::tempdir().unwrap();
    let mut v = vault(&dir.path().join("a.hush"), Some("pw"), "renard");
    let id = v.identity().unwrap();
    assert_eq!(id.handle, format!("renard#{}", id.fingerprint));
    v.set_identity_name("renard roux").unwrap();
    assert_eq!(v.identity().unwrap().handle, format!("renard roux#{}", id.fingerprint), "a new name, the same 4 characters");

    // another key in each investigation, so other characters: they cannot be linked
    let (a, b) = (v.create_investigation("A").unwrap(), v.create_investigation("B").unwrap());
    let (in_a, in_b) = (v.identity_for(a).unwrap(), v.identity_for(b).unwrap());
    assert!(in_a.key != in_b.key && in_a.key != id.key);
    v.set_persona_name(a, Some("lynx".into())).unwrap();
    assert_eq!(v.identity_for(a).unwrap().handle, format!("lynx#{}", in_a.fingerprint));
    assert_eq!(v.resolve_member(a, &format!("LYNX#{}", in_a.fingerprint)).unwrap(), in_a.key);

    // nobody writes the 4 characters themselves, nor hides or reverses letters
    for bad in ["renard#7F3A", "ren\u{202E}ard", "ren\nard", "ren\u{200B}ard", "   ", &"x".repeat(33)] {
        assert!(v.set_identity_name(bad).is_err(), "{bad:?}");
    }
    assert!(v.set_persona_name(a, Some("lynx#0000".into())).is_err());
    assert_eq!(v.identity_for(a).unwrap().name, "lynx");
    v.set_persona_name(a, None).unwrap();
    assert_eq!(v.identity_for(a).unwrap().name, "renard roux");
    // a name received from someone else goes through the same filter
    assert_eq!(handle("renard#7F3A", &in_a.key), format!("renard7F3A#{}", in_a.fingerprint));
}
