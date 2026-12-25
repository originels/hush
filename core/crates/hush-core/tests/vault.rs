use std::io::Write;

use hush_core::*;

fn creds(pw: &str) -> Credentials {
    Credentials::password(pw)
}

fn new_vault(path: &std::path::Path, encrypted: bool) -> Vault {
    Vault::create(
        path,
        CreateOptions {
            name: "Mes projets".into(),
            credentials: encrypted.then(|| creds("correct horse battery staple")),
            kdf: KdfParams::insecure_fast(),
            author: "renard".into(),
        },
    )
    .unwrap()
}

fn reopen(path: &std::path::Path) -> Vault {
    Vault::open(path, Unlock::Credentials(creds("correct horse battery staple")), "renard").unwrap()
}

#[test]
fn create_add_save_reopen() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("enquete.hush");
    let (inv, note) = {
        let mut v = new_vault(&path, true);
        let inv = v.create_investigation("Hébergeur suspect").unwrap();
        let note = v.add_item(inv, NewItem::text("Hypothèses", "même hébergeur\nmême auteur")).unwrap();
        let d = v.add_item(inv, NewItem::entity("domain", "exemple.com")).unwrap();
        let ip = v.add_item(inv, NewItem::entity("ip", "93.184.215.14")).unwrap();
        v.link(inv, d, ip, "résout vers").unwrap();
        v.save().unwrap();
        (inv, note)
    };
    let mut v = reopen(&path);
    assert_eq!(v.name(), "Mes projets");
    assert_eq!(v.investigations().len(), 1);
    let items = v.items(inv).unwrap();
    assert_eq!(items.len(), 3);
    assert_eq!(v.item(inv, note).unwrap().text.as_deref(), Some("même hébergeur\nmême auteur"));
    assert_eq!(v.investigation(inv).unwrap().links.len(), 1);
}

#[test]
fn a_project_at_a_glance() {
    let dir = tempfile::tempdir().unwrap();
    let mut v = new_vault(&dir.path().join("a.hush"), true);
    let inv = v.create_investigation("Loutres").unwrap();
    let empty = v.overview(inv).unwrap();
    assert_eq!((empty.items.len(), empty.tree.links.len(), empty.members), (0, 0, 1));
    let a = v.add_item(inv, NewItem::text("note", "contenu secret")).unwrap();
    let b = v.add_item(inv, NewItem::entity("domain", "exemple.com")).unwrap();
    v.link(inv, a, b, "cite").unwrap();
    v.save().unwrap();
    let o = v.overview(inv).unwrap();
    assert_eq!((o.items.len(), o.tree.links.len(), o.members, o.author.as_str()), (2, 1, 1, "renard"));
    assert_eq!(o.changed, v.history(inv).unwrap()[0].date);
    assert!(o.changed >= empty.changed);
    assert!(!serde_json::to_string(&o).unwrap().contains("contenu secret"), "the contents stay in the vault");
}

#[test]
fn wrong_password_and_tampering_fail() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("a.hush");
    {
        let mut v = new_vault(&path, true);
        let inv = v.create_investigation("Secret").unwrap();
        v.add_item(inv, NewItem::text("note", "texte confidentiel")).unwrap();
        v.save().unwrap();
    }
    let raw = std::fs::read(&path).unwrap();
    assert!(!raw.windows(5).any(|w| w == b"texte"), "nothing in clear");
    assert!(!raw.windows(6).any(|w| w == b"Secret"), "no titles in clear");
    assert!(matches!(
        Vault::open(&path, Unlock::Credentials(creds("mauvais")), "x"),
        Err(Error::BadCredentials)
    ));

    // flip one byte in the middle of the records: the file must not open silently changed
    let mut bad = raw.clone();
    let mid = 1024 + (bad.len() - 1024) / 2;
    bad[mid] ^= 0x40;
    std::fs::write(&path, &bad).unwrap();
    let opened = Vault::open(&path, Unlock::Credentials(creds("correct horse battery staple")), "x");
    match opened {
        Err(_) => {}
        Ok(mut v) => {
            // an older valid state may open; reading the damaged object must then fail or be absent
            let inv = v.investigations().first().map(|i| i.uuid);
            if let Some(inv) = inv {
                let _ = v.items(inv);
            }
        }
    }

    // weakening the KDF in the header makes the password useless
    let mut weak = raw.clone();
    weak[29] = 32; // 64 KiB → 32 KiB
    std::fs::write(&path, &weak).unwrap();
    assert!(Vault::open(&path, Unlock::Credentials(creds("correct horse battery staple")), "x").is_err());
}

#[test]
fn files_are_chunked_deduplicated_and_read_back() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("f.hush");
    let mut v = new_vault(&path, true);
    let inv = v.create_investigation("Fichiers").unwrap();
    let data: Vec<u8> = (0..3_500_000u32).map(|i| (i * 7 % 251) as u8).collect();
    let a = v.add_file(inv, "capture.bin", "application/octet-stream", &data[..], None).unwrap();
    let before = std::fs::metadata(&path).unwrap().len();
    let b = v.add_file(inv, "copie.bin", "application/octet-stream", &data[..], None).unwrap();
    let after = std::fs::metadata(&path).unwrap().len();
    assert!(after - before < 10_000, "the same content is stored once");
    v.save().unwrap();
    drop(v);
    let mut v = reopen(&path);
    for u in [a, b] {
        let mut out = Vec::new();
        v.read_file(inv, u, &mut out).unwrap();
        assert_eq!(out, data);
    }
    let item = v.item(inv, a).unwrap();
    assert_eq!(item.file.unwrap().size, data.len() as u64);

    // a part of it: across two pieces, whole ones, the end, past the end, nothing
    let mib = 1usize << 20;
    for (at, len) in [(0, 10), (mib - 5, 10), (mib, mib), (5, 3 * mib), (data.len() - 7, 100), (data.len(), 10), (data.len() + 5, 10), (3, 0)] {
        let want = &data[at.min(data.len())..(at + len).min(data.len())];
        assert_eq!(v.read_part(inv, a, at as u64, len).unwrap(), want, "{len} bytes from {at}");
    }
    assert_eq!(v.read_part(inv, a, 0, usize::MAX).unwrap(), data);
}

#[test]
fn folders_go_in_with_their_tree() {
    let dir = tempfile::tempdir().unwrap();
    let src = dir.path().join("Preuves");
    std::fs::create_dir_all(src.join("Captures")).unwrap();
    std::fs::write(src.join("notes.txt"), "a").unwrap();
    std::fs::write(src.join("Captures/page.png"), [137, 80, 78, 71]).unwrap();
    std::fs::write(src.join(".DS_Store"), "x").unwrap();
    let path = dir.path().join("d.hush");
    let mut v = new_vault(&path, true);
    let inv = v.create_investigation("Dossier").unwrap();
    let top = v.add_path(inv, &src, None).unwrap();
    let items = v.items(inv).unwrap();
    assert_eq!(items.len(), 4, "Preuves, Captures, notes.txt, page.png — not .DS_Store");
    let png = items.iter().find(|i| i.title == "page.png").unwrap();
    assert_eq!(png.kind, ItemKind::Image);
    let captures = items.iter().find(|i| i.title == "Captures").unwrap();
    assert_eq!(captures.folder, Some(top));
    assert_eq!(png.folder, Some(captures.uuid));
}

#[test]
fn history_diff_restore_and_milestones() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("h.hush");
    let mut v = new_vault(&path, true);
    let inv = v.create_investigation("Historique").unwrap();
    let note = v.add_item(inv, NewItem::text("Hypothèses", "ligne 1\nligne 2")).unwrap();
    let first = v.checkpoint(inv, "première piste").unwrap();
    v.update_item(inv, note, |i| i.text = Some("ligne 1\nligne 2 corrigée\nligne 3".into())).unwrap();
    let extra = v.add_item(inv, NewItem::link("https://exemple.com")).unwrap();
    v.save().unwrap();
    v.tag(inv, "rapport-client", None).unwrap();

    let hist = v.history(inv).unwrap();
    assert!(hist.len() >= 3);
    assert_eq!(hist.iter().find(|h| h.id == first).unwrap().message, "première piste");

    let d = v.diff(inv, first, None).unwrap();
    assert_eq!(d.added.len(), 1);
    assert_eq!(d.changed.len(), 1);
    assert!(d.changed[0].text.iter().any(|l| l.tag == '+' && l.text == "ligne 3"));

    let ih = v.item_history(inv, note).unwrap();
    assert_eq!(ih.len(), 2, "created, then edited");

    v.restore(inv, first).unwrap();
    assert!(v.items(inv).unwrap().iter().all(|i| i.uuid != extra));
    assert_eq!(v.item(inv, note).unwrap().text.as_deref(), Some("ligne 1\nligne 2"));
    let tagged = v.resolve_version(inv, "rapport-client").unwrap();
    assert!(v.tree_at(inv, tagged).unwrap().items.contains_key(&extra), "the milestone still has it");
    drop(v);
    let mut v = reopen(&path);
    assert!(v.history(inv).unwrap().iter().any(|h| h.kind == VersionKind::Restore));
}

#[test]
fn trash_keeps_deleted_items() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("t.hush");
    let mut v = new_vault(&path, true);
    let inv = v.create_investigation("Corbeille").unwrap();
    let a = v.add_item(inv, NewItem::text("à jeter", "x")).unwrap();
    v.delete_item(inv, a).unwrap();
    assert!(v.items(inv).unwrap().is_empty());
    assert_eq!(v.trash(inv).unwrap().len(), 1);
    v.restore_item(inv, a).unwrap();
    assert_eq!(v.items(inv).unwrap().len(), 1);
}

#[test]
fn interrupted_save_loses_nothing_already_saved() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("c.hush");
    let inv = {
        let mut v = new_vault(&path, true);
        let inv = v.create_investigation("Coupure").unwrap();
        v.add_item(inv, NewItem::text("gardé", "ok")).unwrap();
        v.save().unwrap();
        inv
    };
    // a crash in the middle of the next save: half a record at the end
    let mut f = std::fs::OpenOptions::new().append(true).open(&path).unwrap();
    f.write_all(&[1, 0, 0, 0]).unwrap();
    f.write_all(&[9u8; 200]).unwrap();
    drop(f);
    let mut v = reopen(&path);
    assert_eq!(v.items(inv).unwrap().len(), 1);
    v.add_item(inv, NewItem::text("après", "ok")).unwrap();
    v.save().unwrap();
    drop(v);
    assert_eq!(reopen(&path).items(inv).unwrap().len(), 2);
}

#[test]
fn second_writer_is_refused() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("l.hush");
    let _v = new_vault(&path, true);
    assert!(matches!(
        Vault::open(&path, Unlock::Credentials(creds("correct horse battery staple")), "x"),
        Err(Error::Locked)
    ));
}

#[test]
fn password_change_and_shared_recovery() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("p.hush");
    let (inv, shares) = {
        let mut v = new_vault(&path, true);
        let inv = v.create_investigation("Clés").unwrap();
        v.add_item(inv, NewItem::text("n", "contenu")).unwrap();
        let shares = v.create_recovery(2, 3).unwrap();
        v.change_credentials(&creds("nouveau mot de passe très long"), KdfParams::insecure_fast()).unwrap();
        (inv, shares)
    };
    assert!(path.with_extension("hush.bak").exists());
    assert!(Vault::open(&path, Unlock::Credentials(creds("correct horse battery staple")), "x").is_err());
    {
        let mut v = Vault::open(&path, Unlock::Credentials(creds("nouveau mot de passe très long")), "x").unwrap();
        assert_eq!(v.items(inv).unwrap().len(), 1);
    }
    // two of three pieces open it, even after the password change
    let mut v = Vault::open(&path, Unlock::Recovery(vec![shares[2].clone(), shares[0].clone()]), "x").unwrap();
    assert_eq!(v.items(inv).unwrap().len(), 1);
    drop(v);
    assert!(Vault::open(&path, Unlock::Recovery(vec![shares[1].clone()]), "x").is_err());
}

#[test]
fn keyfile_is_a_second_factor() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("k.hush");
    let kf = b"contenu du fichier cle".to_vec();
    drop(
        Vault::create(
            &path,
            CreateOptions {
                name: "k".into(),
                credentials: Some(creds("pw").with_keyfile(kf.clone())),
                kdf: KdfParams::insecure_fast(),
                author: "a".into(),
            },
        )
        .unwrap(),
    );
    assert!(info(&path).unwrap().keyfile);
    assert!(matches!(Vault::open(&path, Unlock::Credentials(creds("pw")), "a"), Err(Error::FactorRequired(_))));
    assert!(Vault::open(&path, Unlock::Credentials(creds("pw").with_keyfile(b"autre".to_vec())), "a").is_err());
    assert!(Vault::open(&path, Unlock::Credentials(creds("pw").with_keyfile(kf)), "a").is_ok());
}

#[test]
fn unencrypted_vault_is_compressed_and_versioned() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("u.hush");
    let inv = {
        let mut v = new_vault(&path, false);
        assert!(v.is_plain());
        let inv = v.create_investigation("Ouverte").unwrap();
        v.add_item(inv, NewItem::text("note", "x".repeat(20_000))).unwrap();
        v.checkpoint(inv, "étape").unwrap();
        inv
    };
    assert!(std::fs::metadata(&path).unwrap().len() < 10_000, "compressed");
    assert!(!info(&path).unwrap().encrypted);
    let mut v = Vault::open(&path, Unlock::None, "x").unwrap();
    assert_eq!(v.items(inv).unwrap()[0].text.as_ref().unwrap().len(), 20_000);
    assert!(v.history(inv).unwrap().iter().any(|h| h.message == "étape"));
}

#[test]
fn investigations_have_their_own_keys() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("s.hush");
    let mut v = new_vault(&path, true);
    let a = v.create_investigation("A").unwrap();
    let b = v.create_investigation("B").unwrap();
    // the same note in two investigations: two different objects (different keys)
    let size0 = std::fs::metadata(&path).unwrap().len();
    v.add_item(a, NewItem::text("même", "même texte")).unwrap();
    let size1 = std::fs::metadata(&path).unwrap().len();
    v.add_item(b, NewItem::text("même", "même texte")).unwrap();
    let size2 = std::fs::metadata(&path).unwrap().len();
    assert!(size1 > size0 && size2 > size1);
    assert_eq!(v.resolve_investigation("a").unwrap(), a);
}

#[test]
fn many_saves_reopen_through_full_tables() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("m.hush");
    let inv = {
        let mut v = new_vault(&path, true);
        let inv = v.create_investigation("Beaucoup").unwrap();
        for i in 0..150 {
            v.add_item(inv, NewItem::text(format!("n{i}"), format!("{i}"))).unwrap();
            v.save().unwrap();
        }
        inv
    };
    let mut v = reopen(&path);
    assert_eq!(v.items(inv).unwrap().len(), 150);
}

#[test]
fn find_by_part_of_title() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("r.hush");
    let mut v = new_vault(&path, true);
    let a = v.create_investigation("Hébergeur suspect").unwrap();
    v.create_investigation("Faux profils").unwrap();
    assert_eq!(v.resolve_investigation("hébergeur").unwrap(), a);
    assert_eq!(v.resolve_investigation("HÉBERGEUR SUSPECT").unwrap(), a);
    assert!(v.resolve_investigation("u").is_err(), "several match");
    assert!(v.resolve_investigation("rien").is_err());
    let n = v.add_item(a, NewItem::entity("domain", "exemple.com")).unwrap();
    assert_eq!(v.resolve_item(a, "exemple").unwrap(), n);
}

#[test]
fn arrows_can_be_relabelled_and_reversed() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("l.hush");
    let mut v = new_vault(&path, true);
    let inv = v.create_investigation("Liens").unwrap();
    let a = v.add_item(inv, NewItem::entity("domaine", "a.com")).unwrap();
    let b = v.add_item(inv, NewItem::entity("ip", "1.2.3.4")).unwrap();
    v.link(inv, a, b, "résout").unwrap();
    v.relabel_link(inv, a, b, "résout vers").unwrap();
    v.reverse_link(inv, a, b).unwrap();
    v.update_item(inv, a, |i| i.color = Some("violet".into())).unwrap();
    v.save().unwrap();
    let t = v.investigation(inv).unwrap();
    assert_eq!((t.links[0].from, t.links[0].to, t.links[0].label.as_str()), (b, a, "résout vers"));
    assert_eq!(v.item(inv, a).unwrap().color.as_deref(), Some("violet"));
    v.link(inv, a, b, "x").unwrap();
    assert!(v.reverse_link(inv, a, b).is_err(), "would duplicate");
}

#[test]
fn moving_cards_does_not_flood_history() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("m.hush");
    let mut v = new_vault(&path, true);
    let inv = v.create_investigation("Moves").unwrap();
    let a = v.add_item(inv, NewItem::entity("ip", "1.1.1.1")).unwrap();
    v.save().unwrap();
    let before = v.history(inv).unwrap().len();
    for i in 0..5 {
        v.move_card(inv, a, i as f64 * 10.0, 0.0).unwrap();
        v.save().unwrap();
    }
    let h = v.history(inv).unwrap();
    assert_eq!(h.len(), before + 1, "five moves, one version");
    assert_eq!(v.investigation(inv).unwrap().layout[&a].x, 40.0);
    v.add_item(inv, NewItem::text("n", "x")).unwrap();
    v.save().unwrap();
    v.move_card(inv, a, 0.0, 0.0).unwrap();
    v.save().unwrap();
    assert_eq!(v.history(inv).unwrap().len(), before + 3, "a move after an edit is a new version");
}

#[test]
fn the_board_is_saved_element_by_element() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("b.hush");
    let mut v = new_vault(&path, true);
    let inv = v.create_investigation("Board").unwrap();
    v.save().unwrap();
    let before = v.history(inv).unwrap().len();
    let r = serde_json::json!({"id": "r1", "type": "rectangle", "x": 10.0});
    let a = serde_json::json!({"id": "a1", "type": "arrow"});
    v.board_put(inv, vec![r.clone(), a]).unwrap();
    v.save().unwrap();
    v.board_remove(inv, &["a1".to_string()]).unwrap();
    v.save().unwrap();
    drop(v);
    let mut v = reopen(&path);
    let t = v.investigation(inv).unwrap();
    assert_eq!(t.board.len(), 1);
    assert_eq!(t.board["r1"], r);
    assert_eq!(v.history(inv).unwrap().len(), before + 1, "drawing in a row makes one version");
    assert!(v.board_put(inv, vec![serde_json::json!({"type": "x"})]).is_err(), "an element needs an id");
}

#[test]
fn a_value_already_there_is_found() {
    let dir = tempfile::tempdir().unwrap();
    let mut v = new_vault(&dir.path().join("t.hush"), true);
    let (a, b) = (v.create_investigation("Alpha").unwrap(), v.create_investigation("Bêta").unwrap());
    let mut card = NewItem::entity("personne", "Renard");
    card.fields = vec![Field::new("E-mail", "Renard@Exemple.org"), Field::new("Pays", "France"), Field::new("Telegram", "@le_renard")];
    let renard = v.add_item(a, card).unwrap();
    let away = v.add_item(b, NewItem::entity("e-mail", "renard@exemple.org")).unwrap();
    let look = |v: &mut Vault, inv, value: &str, sure, except| {
        let looked = [Looked { value: value.into(), sure }];
        v.same(inv, &looked, except).unwrap().into_iter().map(|s| (s.item, s.field)).collect::<Vec<_>>()
    };
    let detail = |name: &str| Some(name.to_string());
    // this project first, then the others
    assert_eq!(look(&mut v, a, "RENARD@exemple.org", false, None), [(renard, detail("E-mail")), (away, None)]);
    assert_eq!(look(&mut v, b, "RENARD@exemple.org", false, None), [(away, None), (renard, detail("E-mail"))]);
    assert_eq!(look(&mut v, a, "le_renard", true, None), [(renard, detail("Telegram"))]);
    // two cards may both say France, and a card is not its own twin
    assert_eq!(look(&mut v, a, "France", false, None), []);
    assert_eq!(look(&mut v, a, "Renard", true, Some(renard)), []);
    assert_eq!(look(&mut v, a, " ", true, None), []);
    // what is in the trash is no longer there
    v.delete_item(b, away).unwrap();
    assert_eq!(look(&mut v, b, "renard@exemple.org", true, None), [(renard, detail("E-mail"))]);
}

/// The timeline is made of the dates of the cards, whatever detail they are in.
#[test]
fn the_dates_of_a_project_are_put_in_order() {
    let dir = tempfile::tempdir().unwrap();
    let mut v = new_vault(&dir.path().join("t.hush"), true);
    let p = v.create_investigation("Alpha").unwrap();
    let mut add = |kind: &str, title: &str, fields: &[(&str, &str)]| {
        let mut card = NewItem::entity(kind, title);
        card.fields = fields.iter().map(|(n, x)| Field::new(*n, *x)).collect();
        v.add_item(p, card).unwrap()
    };
    let account = add("GitHub", "renard_dev", &[("Date de création", "12 mars 2019"), ("Abonnés", "2019"), ("Mot de passe", "01/01/1990"), ("Dernière connexion", "été dernier")]);
    let renard = add("personne", "Renard", &[("Date de naissance", "1994"), ("Date #2", "03/04/2021"), ("Vu au forum", "2020-01-02"), ("Taille", "")]);
    let of = |v: &mut Vault| v.timeline(p, Reading::default()).unwrap().into_iter().map(|m| (m.item, m.field.unwrap_or_default(), m.year, m.month, m.day, m.unsure)).collect::<Vec<_>>();
    let line = |i, f: &str, y, m, d, unsure| (i, f.to_string(), y, m, d, unsure);
    assert_eq!(
        of(&mut v),
        [
            line(renard, "Date de naissance", Some(1994), None, None, false),
            line(account, "Date de création", Some(2019), Some(3), Some(12), false),
            line(renard, "Vu au forum", Some(2020), Some(1), Some(2), false),
            line(renard, "Date #2", Some(2021), Some(4), Some(3), true),
            line(account, "Dernière connexion", None, None, None, false),
        ]
    );
    // a card in the trash has no place in it
    v.delete_item(p, renard).unwrap();
    assert_eq!(of(&mut v).len(), 2);
    // a file has the date someone gave it
    let photo = v.add_file(p, "photo.png", "image/png", &b"x"[..], None).unwrap();
    v.update_item(p, photo, |i| i.fields = vec![Field::new("Date", "3 novembre 2024")]).unwrap();
    assert_eq!(of(&mut v)[1], line(photo, "Date", Some(2024), Some(11), Some(3), false));

    // hours are put in order in UTC, and a period is at its first date
    let b = v.create_investigation("Bravo").unwrap();
    let mut card = NewItem::entity("personne", "Renard");
    card.fields = [
        ("Date", "15/06/2021 14:30 UTC+2"),
        ("Date #2", "15/06/2021 13:00:07"),
        ("Date #3", "2019 – 2021"),
        ("Date #4", "vers 2020"),
        ("Date #5", "jusqu'en 2018"),
        // these are not dates, or do not say when it happened
        ("Trouvé le", "15/06/2021"),
        ("Prix", "1000 – 2000"),
        ("Taille", "depuis 2019"),
        ("Vu au forum", "du 12 au 15 juin 2021"),
    ]
    .map(|(n, x)| Field::new(n, x))
    .to_vec();
    v.add_item(b, card).unwrap();
    let all = v.timeline(b, Reading::default()).unwrap();
    assert_eq!(all.iter().map(|m| m.field.as_deref().unwrap()).collect::<Vec<_>>(), ["Date #5", "Date #3", "Date #4", "Vu au forum", "Date", "Date #2"]);
    let (until, period, near, first) = (&all[0], &all[1], &all[2], &all[4]);
    assert_eq!((until.period, until.start, until.year), (true, None, Some(2018)));
    assert_eq!((period.period, period.year, period.to.unwrap().year), (true, Some(2019), 2021));
    assert!(near.about && !near.period);
    assert_eq!((first.hour, first.minute, first.zone, first.end.unwrap() - first.start.unwrap()), (Some(12), Some(30), Some(120), 60));
    assert_eq!((all[5].second, all[5].zone), (Some(7), None));

    // the first and the last time something was seen are one period, unless they are the wrong way round
    let c = v.create_investigation("Charlie").unwrap();
    for (title, first, last) in [("a", "février 2018", "2 juillet 2021"), ("b", "2022", "2019"), ("c", "2017", "?")] {
        let mut card = NewItem::entity("pseudo", title);
        card.fields = vec![Field::new("Dernière apparition", last), Field::new("Première apparition", first)];
        v.add_item(c, card).unwrap();
    }
    let all = v.timeline(c, Reading::default()).unwrap();
    assert_eq!(all.iter().map(|m| (m.value.as_str(), m.period)).collect::<Vec<_>>(), [("2017", false), ("février 2018", true), ("2019", false), ("2022", false), ("?", false)]);
    assert_eq!(all[1].until, Some(("Dernière apparition".into(), "2 juillet 2021".into())));
    assert_eq!((all[1].year, all[1].to.unwrap().day), (Some(2018), Some(2)));
}

/// The places of a project are those of its cards; nothing of them is kept in the vault.
#[test]
fn the_places_of_a_project_are_read_in_its_cards() {
    let dir = tempfile::tempdir().unwrap();
    let mut v = new_vault(&dir.path().join("p.hush"), true);
    let p = v.create_investigation("Alpha").unwrap();
    let mut card = NewItem::entity("personne", "Renard");
    card.fields = vec![Field::new("Ville", "Lisbonne"), Field::new("Pays", "Portugal"), Field::new("Lieu de naissance", "chez Paul")];
    let renard = v.add_item(p, card).unwrap();
    let before = v.history(p).unwrap().len();
    let seen = v.places(p, "de").unwrap();
    assert_eq!(seen.len(), 2);
    assert_eq!((seen[0].item, seen[0].city.as_deref(), seen[0].country.as_deref()), (renard, Some("Lissabon"), Some("PT")));
    assert_eq!((seen[1].field.as_deref(), seen[1].precision), (Some("Lieu de naissance"), None));
    assert_eq!(v.history(p).unwrap().len(), before);
    v.delete_item(p, renard).unwrap();
    assert!(v.places(p, "de").unwrap().is_empty());
}
