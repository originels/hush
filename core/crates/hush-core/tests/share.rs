//! Sharing an investigation through a file, receiving it, merging what comes back.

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

/// A copy by file is apart from the original: renard lets hibou in as a writer, and sends the decision.
fn let_in(a: &mut Vault, b: &mut Vault, inv: uuid::Uuid, dir: &Path) {
    let key = b.identity_for(inv).unwrap().key;
    a.admit_member(inv, &key, "hibou", Role::Writer).unwrap();
    let p = dir.join("entree.hush");
    let code = a.share(inv, &p, KdfParams::insecure_fast()).unwrap();
    b.receive(&p, &code).unwrap();
}

fn title(v: &mut Vault, inv: uuid::Uuid, item: uuid::Uuid) -> String {
    v.item(inv, item).unwrap().title
}

/// renard's vault with one investigation: a domain, an ip, an arrow, a note and a file.
fn setup(dir: &Path, password: Option<&str>) -> (Vault, uuid::Uuid, uuid::Uuid, uuid::Uuid) {
    let mut a = vault(&dir.join("renard.hush"), password, "renard");
    let other = a.create_investigation("Privée").unwrap();
    a.add_item(other, NewItem::text("secret", "ne doit pas partir")).unwrap();
    let inv = a.create_investigation("Hébergeur suspect").unwrap();
    let d = a.add_item(inv, NewItem::entity("domain", "exemple.com")).unwrap();
    let ip = a.add_item(inv, NewItem::entity("ip", "93.184.215.14")).unwrap();
    a.link(inv, d, ip, "résout vers").unwrap();
    let note = a.add_item(inv, NewItem::text("Hypothèses", "même hébergeur\n")).unwrap();
    a.add_file(inv, "whois.txt", "text/plain", &b"Registrar: Exemple SARL"[..], None).unwrap();
    a.save().unwrap();
    (a, inv, d, note)
}

#[test]
fn a_share_brings_one_investigation_and_its_history() {
    let dir = tempfile::tempdir().unwrap();
    let (mut a, inv, d, _) = setup(dir.path(), Some("mot de passe de renard"));
    let pkg = dir.path().join("partage.hush");
    let code = a.share(inv, &pkg, KdfParams::insecure_fast()).unwrap();
    assert_eq!(code.len(), 24, "5 groupes de 4 : {code}");

    let raw = std::fs::read(&pkg).unwrap();
    assert!(!raw.windows(7).any(|w| w == b"exemple"), "the share is encrypted");

    let mut b = vault(&dir.path().join("hibou.hush"), Some("mot de passe de hibou"), "hibou");
    // typed in lower case, without dashes
    let got = b.receive(&pkg, &code.replace('-', " ").to_lowercase()).unwrap();
    assert_eq!(got.len(), 1, "only the shared investigation");
    assert_eq!(got[0].outcome, Outcome::New);
    assert_eq!(got[0].added, 4);
    assert_eq!(b.investigations().len(), 1);
    let copy = got[0].investigation;
    assert_eq!(title(&mut b, copy, d), "exemple.com");
    assert_eq!(b.investigation(copy).unwrap().links.len(), 1);
    let file = b.items(copy).unwrap().into_iter().find(|i| i.file.is_some()).unwrap();
    let mut out = Vec::new();
    b.read_file(copy, file.uuid, &mut out).unwrap();
    assert_eq!(out, b"Registrar: Exemple SARL");
    assert_eq!(b.history(copy).unwrap().len(), a.history(inv).unwrap().len() + 1, "the whole history came");

    // still there after closing
    let path = b.path().to_path_buf();
    drop(b);
    let mut b = Vault::open(&path, Unlock::Credentials(Credentials::password("mot de passe de hibou")), "hibou").unwrap();
    assert_eq!(title(&mut b, copy, d), "exemple.com");
}

#[test]
fn a_wrong_code_is_refused() {
    let dir = tempfile::tempdir().unwrap();
    let (mut a, inv, _, _) = setup(dir.path(), Some("mot de passe de renard"));
    let pkg = dir.path().join("partage.hush");
    a.share(inv, &pkg, KdfParams::insecure_fast()).unwrap();
    let mut b = vault(&dir.path().join("hibou.hush"), Some("pw"), "hibou");
    assert!(matches!(b.receive(&pkg, "AAAA-BBBB-CCCC-DDDD-EEEE"), Err(Error::BadCredentials)));
    assert!(b.investigations().is_empty());
}

#[test]
fn changes_on_both_sides_are_merged() {
    let dir = tempfile::tempdir().unwrap();
    let (mut a, inv, d, note) = setup(dir.path(), Some("pw renard"));
    let p1 = dir.path().join("aller.hush");
    let code = a.share(inv, &p1, KdfParams::insecure_fast()).unwrap();
    let mut b = vault(&dir.path().join("hibou.hush"), Some("pw hibou"), "hibou");
    b.receive(&p1, &code).unwrap();
    let_in(&mut a, &mut b, inv, dir.path());

    // hibou: a new person, a longer note
    let person = b.add_item(inv, NewItem::entity("person", "Jean Exemple")).unwrap();
    b.link(inv, person, d, "possède").unwrap();
    b.update_item(inv, note, |i| i.text = Some("même hébergeur\nmême auteur (hibou)\n".into())).unwrap();
    b.save().unwrap();
    // renard, meanwhile: renames the domain, adds to the note too
    a.update_item(inv, d, |i| i.title = "exemple.com (principal)".into()).unwrap();
    a.update_item(inv, note, |i| i.text = Some("même hébergeur\nvu le 18/12 (renard)\n".into())).unwrap();
    a.save().unwrap();

    let p2 = dir.path().join("retour.hush");
    let code = b.share(inv, &p2, KdfParams::insecure_fast()).unwrap();
    let got = a.receive(&p2, &code).unwrap();
    assert_eq!(got[0].outcome, Outcome::Merged);
    assert_eq!(got[0].added, 1);
    assert_eq!(got[0].conflicts, 0);
    assert_eq!(title(&mut a, inv, person), "Jean Exemple");
    assert_eq!(title(&mut a, inv, d), "exemple.com (principal)", "renard's rename stays");
    assert_eq!(
        a.item(inv, note).unwrap().text.as_deref(),
        Some("même hébergeur\nvu le 18/12 (renard)\nmême auteur (hibou)\n"),
        "both additions to the note are kept"
    );
    assert_eq!(a.investigation(inv).unwrap().links.len(), 2);
    let h = a.history(inv).unwrap();
    assert_eq!(h[0].kind, VersionKind::Merge);
    assert_eq!(h[0].parents.len(), 2);
    assert_eq!(a.investigations().len(), 2, "renard's private investigation is still there");

    // back to hibou: renard's copy contains everything hibou had, so hibou just moves forward
    let p3 = dir.path().join("encore.hush");
    let code = a.share(inv, &p3, KdfParams::insecure_fast()).unwrap();
    let got = b.receive(&p3, &code).unwrap();
    assert_eq!(got[0].outcome, Outcome::FastForward);
    assert_eq!(title(&mut b, inv, d), "exemple.com (principal)");
    // and once more: nothing new
    let got = b.receive(&p3, &code).unwrap();
    assert_eq!(got[0].outcome, Outcome::UpToDate);
}

#[test]
fn the_same_field_changed_twice_waits_for_a_choice() {
    let dir = tempfile::tempdir().unwrap();
    let (mut a, inv, d, _) = setup(dir.path(), Some("pw renard"));
    let p1 = dir.path().join("aller.hush");
    let code = a.share(inv, &p1, KdfParams::insecure_fast()).unwrap();
    let mut b = vault(&dir.path().join("hibou.hush"), Some("pw hibou"), "hibou");
    b.receive(&p1, &code).unwrap();
    let_in(&mut a, &mut b, inv, dir.path());

    a.update_item(inv, d, |i| i.title = "exemple.org".into()).unwrap();
    a.save().unwrap();
    b.update_item(inv, d, |i| {
        i.title = "exemple.net".into();
        i.starred = true;
    })
    .unwrap();
    b.save().unwrap();

    let p2 = dir.path().join("retour.hush");
    let code = b.share(inv, &p2, KdfParams::insecure_fast()).unwrap();
    let got = a.receive(&p2, &code).unwrap();
    assert_eq!(got[0].conflicts, 1);
    let tree = a.investigation(inv).unwrap();
    assert_eq!(tree.conflicts.len(), 1);
    assert_eq!(tree.conflicts[0].fields, vec!["title".to_string()]);
    assert_eq!(tree.conflicts[0].theirs_author, "hibou");
    let item = a.item(inv, d).unwrap();
    assert_eq!(item.title, "exemple.org", "ours until someone chooses");
    assert!(item.starred, "the field only hibou changed is taken");
    let (ours, theirs) = a.conflict_items(inv, d).unwrap();
    assert_eq!((ours.title.as_str(), theirs.title.as_str()), ("exemple.org", "exemple.net"));

    a.resolve_conflict(inv, d, true).unwrap();
    a.save().unwrap();
    assert_eq!(title(&mut a, inv, d), "exemple.net");
    assert!(a.investigation(inv).unwrap().conflicts.is_empty());
}

#[test]
fn a_deleted_item_changed_elsewhere_comes_back() {
    let dir = tempfile::tempdir().unwrap();
    let (mut a, inv, d, _) = setup(dir.path(), None);
    let p1 = dir.path().join("aller.hush");
    let code = a.share(inv, &p1, KdfParams::insecure_fast()).unwrap();
    let mut b = vault(&dir.path().join("hibou.hush"), None, "hibou");
    b.receive(&p1, &code).unwrap();
    let_in(&mut a, &mut b, inv, dir.path());
    a.delete_item(inv, d).unwrap();
    a.save().unwrap();
    b.update_item(inv, d, |i| i.source = Some("whois".into())).unwrap();
    b.save().unwrap();
    let p2 = dir.path().join("retour.hush");
    let code = b.share(inv, &p2, KdfParams::insecure_fast()).unwrap();
    a.receive(&p2, &code).unwrap();
    let item = a.item(inv, d).unwrap();
    assert_eq!(item.source.as_deref(), Some("whois"), "nothing is lost");
    assert!(a.investigation(inv).unwrap().items.contains_key(&d));
}

#[test]
fn unencrypted_and_encrypted_vaults_can_share() {
    let dir = tempfile::tempdir().unwrap();
    // renard's vault is not encrypted; the share still is
    let (mut a, inv, d, _) = setup(dir.path(), None);
    let p1 = dir.path().join("aller.hush");
    let code = a.share(inv, &p1, KdfParams::insecure_fast()).unwrap();
    assert!(!std::fs::read(&p1).unwrap().windows(7).any(|w| w == b"exemple"));

    let hibou = dir.path().join("hibou.hush");
    let mut b = vault(&hibou, Some("pw hibou"), "hibou");
    b.receive(&p1, &code).unwrap();
    let_in(&mut a, &mut b, inv, dir.path());
    b.update_item(inv, d, |i| i.title = "exemple.com (vérifié)".into()).unwrap();
    b.save().unwrap();
    assert!(!std::fs::read(&hibou).unwrap().windows(7).any(|w| w == b"exemple"), "encrypted at hibou's");

    let p2 = dir.path().join("retour.hush");
    let code = b.share(inv, &p2, KdfParams::insecure_fast()).unwrap();
    let got = a.receive(&p2, &code).unwrap();
    assert_eq!(got[0].outcome, Outcome::FastForward, "the history is recognised across both kinds of vault");
    assert_eq!(title(&mut a, inv, d), "exemple.com (vérifié)");
}

#[test]
fn free_details_merge_name_by_name() {
    let dir = tempfile::tempdir().unwrap();
    let (mut a, inv, d, _) = setup(dir.path(), None);
    a.update_item(inv, d, |i| i.fields = vec![Field::new("Registrar", "OVH"), Field::new("Pays", "FR")]).unwrap();
    a.save().unwrap();
    let p1 = dir.path().join("aller.hush");
    let code = a.share(inv, &p1, KdfParams::insecure_fast()).unwrap();
    let mut b = vault(&dir.path().join("hibou.hush"), None, "hibou");
    b.receive(&p1, &code).unwrap();
    let_in(&mut a, &mut b, inv, dir.path());
    assert_eq!(b.item(inv, d).unwrap().field("registrar"), Some("OVH"), "names are found whatever the case");

    // renard adds one detail and removes another; hibou adds a different one: no conflict
    a.update_item(inv, d, |i| i.fields = vec![Field::new("Registrar", "OVH"), Field::new("Hébergeur", "Hetzner")]).unwrap();
    a.save().unwrap();
    b.update_item(inv, d, |i| i.fields.push(Field::new("Telegram", "@exemple"))).unwrap();
    b.save().unwrap();
    let p2 = dir.path().join("retour.hush");
    let code = b.share(inv, &p2, KdfParams::insecure_fast()).unwrap();
    let got = a.receive(&p2, &code).unwrap();
    assert_eq!(got[0].conflicts, 0);
    let names: Vec<(String, String)> = a.item(inv, d).unwrap().fields.into_iter().map(|f| (f.name, f.value)).collect();
    assert_eq!(
        names,
        vec![("Registrar".into(), "OVH".into()), ("Hébergeur".into(), "Hetzner".into()), ("Telegram".into(), "@exemple".into())],
        "ours in order, then theirs; « Pays » stays removed"
    );

    // both change the same detail: a conflict named after it, the rest is merged
    let p3 = dir.path().join("encore.hush");
    let code = a.share(inv, &p3, KdfParams::insecure_fast()).unwrap();
    b.receive(&p3, &code).unwrap();
    a.update_item(inv, d, |i| i.fields[0].value = "Gandi".into()).unwrap();
    a.save().unwrap();
    b.update_item(inv, d, |i| {
        i.fields[0].value = "Namecheap".into();
        i.fields[2].value = "@exemple_officiel".into();
    })
    .unwrap();
    b.save().unwrap();
    let p4 = dir.path().join("re.hush");
    let code = b.share(inv, &p4, KdfParams::insecure_fast()).unwrap();
    let got = a.receive(&p4, &code).unwrap();
    assert_eq!(got[0].conflicts, 1);
    assert_eq!(a.investigation(inv).unwrap().conflicts[0].fields, vec!["Registrar".to_string()]);
    let item = a.item(inv, d).unwrap();
    assert_eq!(item.field("Registrar"), Some("Gandi"), "ours until someone chooses");
    assert_eq!(item.field("Telegram"), Some("@exemple_officiel"), "the detail only hibou changed is taken");
    let (_, theirs) = a.conflict_items(inv, d).unwrap();
    assert_eq!(theirs.field("Registrar"), Some("Namecheap"));
}

#[test]
fn details_are_cleaned_on_the_way_in() {
    let got = clean_fields(vec![
        Field::new(" Pays ", " FR "),
        Field::new("vide", "  "),
        Field::new("", "sans nom"),
        Field::new("pays", "BE"),
    ]);
    assert_eq!(got, vec![Field::new("Pays", "BE")], "trimmed, empty ones dropped, one per name");
}

#[test]
fn the_order_of_the_details_follows_who_moved_them() {
    let dir = tempfile::tempdir().unwrap();
    let (mut a, inv, d, _) = setup(dir.path(), Some("pw renard"));
    let f = |l: &[(&str, &str)]| l.iter().map(|(n, v)| Field::new(*n, *v)).collect::<Vec<_>>();
    a.update_item(inv, d, |i| i.fields = f(&[("Pays", "FR"), ("Ville", "Lyon"), ("ASN", "1")])).unwrap();
    a.save().unwrap();
    let p1 = dir.path().join("aller.hush");
    let code = a.share(inv, &p1, KdfParams::insecure_fast()).unwrap();
    let mut b = vault(&dir.path().join("hibou.hush"), Some("pw hibou"), "hibou");
    b.receive(&p1, &code).unwrap();
    let_in(&mut a, &mut b, inv, dir.path());

    // hibou moves them, and the link; renard changes one and adds one meanwhile
    b.update_item(inv, d, |i| {
        i.fields = f(&[("ASN", "1"), ("Pays", "FR"), ("Ville", "Lyon")]);
        i.url_at = Some(0);
    }).unwrap();
    b.save().unwrap();
    a.update_item(inv, d, |i| i.fields = f(&[("Pays", "FR"), ("Ville", "Paris"), ("ASN", "1"), ("FAI", "x")])).unwrap();
    a.save().unwrap();
    let p2 = dir.path().join("retour.hush");
    let code = b.share(inv, &p2, KdfParams::insecure_fast()).unwrap();
    let got = a.receive(&p2, &code).unwrap();
    assert_eq!(got[0].conflicts, 0, "an order is not worth a question");
    let i = a.item(inv, d).unwrap();
    assert_eq!(i.fields, f(&[("ASN", "1"), ("Pays", "FR"), ("Ville", "Paris"), ("FAI", "x")]));
    assert_eq!(i.url_at, Some(0));
}
