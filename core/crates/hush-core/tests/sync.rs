//! The Tor sync protocol, over a local socket pair instead of Tor.

use std::os::unix::net::UnixStream;
use std::path::Path;
use std::sync::Mutex;
use std::thread;

use hush_core::*;

fn vault(path: &Path, password: Option<&str>, author: &str) -> Mutex<Vault> {
    let mut v = Vault::create(
        path,
        CreateOptions {
            name: format!("coffre de {author}"),
            credentials: password.map(Credentials::password),
            kdf: KdfParams::insecure_fast(),
            author: author.into(),
        },
    )
    .unwrap();
    v.set_sync_enabled(true).unwrap();
    // in the app, Tor computes the address from the secret; any 56 base32 characters do here
    let addr = format!("{}.onion", author.chars().cycle().take(56).collect::<String>().replace(|c: char| !c.is_ascii_lowercase(), "a"));
    v.set_onion_address(&addr).unwrap();
    Mutex::new(v)
}

/// Runs one session: `client` asks, `server` answers.
fn session(client: &Mutex<Vault>, server: &Mutex<Vault>, ask: Ask) -> (Result<Option<Received>>, Result<Option<Received>>) {
    let (a, b) = UnixStream::pair().unwrap();
    let at = door(server, &ask);
    thread::scope(|s| {
        let srv = s.spawn(|| serve_peer_at(server, b, at));
        let cli = sync_with(client, a, ask);
        (cli, srv.join().unwrap())
    })
}

/// The address a session goes to: the investigation's own, found from the link for a token.
fn door(server: &Mutex<Vault>, ask: &Ask) -> Door {
    match ask {
        Ask::Investigation(inv) => Door::Investigation(*inv),
        Ask::Join(token) => {
            let v = server.lock().unwrap();
            v.investigations()
                .into_iter()
                .find(|i| v.links(i.uuid).iter().any(|l| l.code.as_deref().is_some_and(|c| c.ends_with(token.as_str()))))
                .map_or(Door::Vault, |i| Door::Investigation(i.uuid))
        }
    }
}

fn titles(v: &Mutex<Vault>, inv: uuid::Uuid) -> Vec<String> {
    let mut t: Vec<String> = v.lock().unwrap().items(inv).unwrap().into_iter().map(|i| i.title).collect();
    t.sort();
    t
}

#[test]
fn an_invitation_brings_the_investigation_and_makes_a_member() {
    let dir = tempfile::tempdir().unwrap();
    let renard = vault(&dir.path().join("renard.hush"), Some("pw"), "renard");
    let hibou = vault(&dir.path().join("hibou.hush"), None, "hibou");
    let inv = {
        let mut v = renard.lock().unwrap();
        let inv = v.create_investigation("Hébergeur").unwrap();
        v.add_item(inv, NewItem::entity("domain", "exemple.com")).unwrap();
        v.save().unwrap();
        inv
    };
    let code = renard.lock().unwrap().invite(inv).unwrap();
    let (_addr, token) = parse_invite(&code).unwrap();

    let (got, _) = session(&hibou, &renard, Ask::Join(token.clone()));
    let got = got.unwrap().unwrap();
    assert_eq!(got.outcome, Outcome::New);
    assert_eq!(titles(&hibou, inv), vec!["exemple.com"]);

    let names: Vec<String> = renard.lock().unwrap().investigation(inv).unwrap().members.into_iter().map(|m| m.name).collect();
    assert_eq!(names, vec!["renard", "hibou"]);
    let hibou_member = hibou.lock().unwrap().investigation(inv).unwrap().members;
    assert!(hibou_member.iter().any(|m| m.name == "hibou" && m.onion.is_some()), "hibou's copy knows it too");

    // hibou coming back through it is fine, but the link was for one person
    assert!(session(&hibou, &renard, Ask::Join(token.clone())).0.is_ok());
    let loutre = vault(&dir.path().join("loutre.hush"), None, "loutre");
    let (again, _) = session(&loutre, &renard, Ask::Join(token));
    assert!(matches!(&again, Err(Error::Refused(m)) if m == "Ce lien n'est plus valable"), "{again:?}");
}

#[test]
fn changes_made_while_offline_meet_at_the_next_session() {
    let dir = tempfile::tempdir().unwrap();
    let renard = vault(&dir.path().join("renard.hush"), Some("pw"), "renard");
    let hibou = vault(&dir.path().join("hibou.hush"), Some("pw2"), "hibou");
    let inv = renard.lock().unwrap().create_investigation("Hébergeur").unwrap();
    let token = parse_invite(&renard.lock().unwrap().invite(inv).unwrap()).unwrap().1;
    session(&hibou, &renard, Ask::Join(token)).0.unwrap();

    // each on their side, without a connection
    {
        let mut v = renard.lock().unwrap();
        v.add_item(inv, NewItem::text("vu par renard", "note")).unwrap();
        v.save().unwrap();
    }
    {
        let mut v = hibou.lock().unwrap();
        v.add_item(inv, NewItem::text("vu par hibou", "note")).unwrap();
        v.save().unwrap();
    }
    // hibou comes back online: one session, both copies end up equal
    let (cli, srv) = session(&hibou, &renard, Ask::Investigation(inv));
    assert_eq!(srv.unwrap().unwrap().outcome, Outcome::Merged);
    assert_eq!(cli.unwrap().unwrap().outcome, Outcome::FastForward);
    assert_eq!(titles(&renard, inv), vec!["vu par hibou", "vu par renard"]);
    assert_eq!(titles(&hibou, inv), titles(&renard, inv));
    // same content; ids may differ between an encrypted vault and another, the history agrees
    assert_eq!(hibou.lock().unwrap().history(inv).unwrap().len(), renard.lock().unwrap().history(inv).unwrap().len());

    // nothing new: nothing changes, no empty merge versions
    let before = renard.lock().unwrap().history(inv).unwrap().len();
    let (cli, srv) = session(&hibou, &renard, Ask::Investigation(inv));
    assert!(matches!(cli.unwrap().map(|r| r.outcome), None | Some(Outcome::UpToDate)));
    assert!(matches!(srv.unwrap().map(|r| r.outcome), None | Some(Outcome::UpToDate)));
    assert_eq!(renard.lock().unwrap().history(inv).unwrap().len(), before);
    assert!(hibou.lock().unwrap().history(inv).unwrap().iter().all(|v| v.trust == Trust::Verified));
}

#[test]
fn news_can_come_through_another_member() {
    let dir = tempfile::tempdir().unwrap();
    let a = vault(&dir.path().join("a.hush"), None, "renard");
    let b = vault(&dir.path().join("b.hush"), None, "hibou");
    let c = vault(&dir.path().join("c.hush"), None, "loutre");
    let inv = a.lock().unwrap().create_investigation("Hébergeur").unwrap();
    for v in [&b, &c] {
        let token = parse_invite(&a.lock().unwrap().invite(inv).unwrap()).unwrap().1;
        session(v, &a, Ask::Join(token)).0.unwrap();
    }
    {
        let mut v = b.lock().unwrap();
        v.add_item(inv, NewItem::text("de hibou", "note")).unwrap();
        v.save().unwrap();
    }
    session(&b, &a, Ask::Investigation(inv)).0.unwrap(); // hibou syncs with renard, then goes offline
    session(&c, &a, Ask::Investigation(inv)).0.unwrap(); // loutre gets it from renard
    assert_eq!(titles(&c, inv), vec!["de hibou"]);
    let mut v = c.lock().unwrap();
    let h = v.history(inv).unwrap();
    let merge = h.iter().find(|x| x.kind == VersionKind::Merge).expect("renard merged hibou's news");
    let theirs = merge.parents[1];
    assert_eq!(v.verify(theirs).unwrap(), Trust::Verified, "hibou's version, passed on by renard, is still signed by hibou");
    assert!(h.iter().all(|x| x.trust == Trust::Verified));
}

#[test]
fn strangers_are_turned_away() {
    let dir = tempfile::tempdir().unwrap();
    let a = vault(&dir.path().join("a.hush"), None, "renard");
    let x = vault(&dir.path().join("x.hush"), None, "inconnu");
    let inv = a.lock().unwrap().create_investigation("Secret").unwrap();
    let (cli, srv) = session(&x, &a, Ask::Investigation(inv));
    assert!(matches!(cli, Err(Error::Refused(_))));
    assert!(matches!(srv, Err(Error::Refused(_))));
    let (cli, _) = session(&x, &a, Ask::Join("a".repeat(24)));
    assert!(matches!(cli, Err(Error::Refused(_))));
    assert!(x.lock().unwrap().investigations().is_empty());

    // sync off: nobody gets in, even with an invitation made before
    let token = parse_invite(&a.lock().unwrap().invite(inv).unwrap()).unwrap().1;
    a.lock().unwrap().set_sync_enabled(false).unwrap();
    assert!(session(&x, &a, Ask::Join(token)).0.is_err());
}

#[test]
fn invitations_are_checked() {
    assert!(parse_invite("bonjour").is_err());
    assert!(parse_invite("hush:abc:def").is_err());
    let addr = "a".repeat(56);
    let (a, t) = parse_invite(&format!(" HUSH:{addr}:{} ", "b".repeat(24))).unwrap();
    assert_eq!(a, format!("{addr}.onion"));
    assert_eq!(t, "b".repeat(24));
}

#[test]
fn the_choice_to_sync_is_remembered() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("v.hush");
    let opts = || CreateOptions { name: "v".into(), credentials: None, kdf: KdfParams::insecure_fast(), author: "moi".into() };
    let mut v = Vault::create(&path, opts()).unwrap();
    // nothing chosen yet: the app may turn sync on by itself
    assert!(!v.sync_info().chosen && !v.sync_info().enabled);
    v.set_sync_enabled(false).unwrap();
    v.save().unwrap();
    drop(v);
    // turned off once: it stays off, and says so after reopening
    let v = Vault::open(&path, Unlock::None, "moi").unwrap();
    assert!(v.sync_info().chosen && !v.sync_info().enabled);
}

/// The name and picture `v` has for the member called `key`.
fn seen(v: &Mutex<Vault>, inv: uuid::Uuid, key: &str) -> (String, Option<Vec<u8>>) {
    let mut v = v.lock().unwrap();
    let m = v.members_view(inv).unwrap().members.into_iter().find(|m| m.key == key).unwrap();
    let photo = v.member_photo(inv, key).unwrap();
    assert_eq!(m.photo.is_some(), photo.is_some());
    (m.name, photo)
}

#[test]
fn a_picture_and_a_name_follow_at_each_sync() {
    let dir = tempfile::tempdir().unwrap();
    let renard = vault(&dir.path().join("renard.hush"), Some("pw"), "renard");
    let hibou = vault(&dir.path().join("hibou.hush"), None, "hibou");
    let loutre = vault(&dir.path().join("loutre.hush"), None, "loutre");
    let (one, two) = ([0xFF, 0xD8, 0xFF, 1], [0xFF, 0xD8, 0xFF, 2]);
    let inv = {
        let mut v = renard.lock().unwrap();
        v.set_photo(Some(&one)).unwrap();
        let inv = v.create_investigation("Piste").unwrap();
        v.save().unwrap();
        inv
    };
    let ask = Ask::Investigation(inv);
    let run = |a: &Mutex<Vault>, b: &Mutex<Vault>, ask: &Ask| {
        let (x, y) = session(a, b, ask.clone());
        x.unwrap();
        y.unwrap();
    };
    for v in [&hibou, &loutre] {
        let code = renard.lock().unwrap().invite(inv).unwrap();
        run(v, &renard, &Ask::Join(parse_invite(&code).unwrap().1));
    }
    let key = renard.lock().unwrap().key_for(inv).unwrap();
    let versions = |v: &Mutex<Vault>| v.lock().unwrap().history(inv).unwrap().len();
    assert_eq!(seen(&hibou, inv, &key), ("renard".into(), Some(one.to_vec())), "from the first session");
    run(&hibou, &renard, &ask);

    // changed: the new one replaces it, whoever starts the session, without a new version
    let before = versions(&renard);
    {
        let mut v = renard.lock().unwrap();
        v.set_photo(Some(&two)).unwrap();
        v.set_identity_name("renard roux").unwrap();
    }
    run(&renard, &hibou, &ask);
    assert_eq!(seen(&hibou, inv, &key), ("renard roux".into(), Some(two.to_vec())));
    assert_eq!(versions(&renard), before);
    // a member passes it on to another
    run(&loutre, &hibou, &ask);
    assert_eq!(seen(&loutre, inv, &key), ("renard roux".into(), Some(two.to_vec())));

    // kept to oneself: gone from the others, and an old copy does not bring it back
    renard.lock().unwrap().set_photo_shared(false).unwrap();
    run(&hibou, &renard, &ask);
    assert_eq!(seen(&hibou, inv, &key).1, None);
    run(&loutre, &hibou, &ask);
    assert_eq!(seen(&loutre, inv, &key).1, None);
    assert_eq!(renard.lock().unwrap().photo().unwrap(), Some(two.to_vec()), "still here");
    renard.lock().unwrap().set_photo_shared(true).unwrap();
    run(&hibou, &renard, &ask);
    assert_eq!(seen(&hibou, inv, &key).1, Some(two.to_vec()));

    // another name in this investigation only: the picture would say who it is
    renard.lock().unwrap().set_persona_name(inv, Some("anonyme".into())).unwrap();
    run(&hibou, &renard, &ask);
    assert_eq!(seen(&hibou, inv, &key), ("anonyme".into(), None));
}
