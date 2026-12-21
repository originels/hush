//! One face per investigation: its own key and its own Tor address (docs/PERMISSIONS.md).

use std::os::unix::net::UnixStream;
use std::path::Path;
use std::sync::Mutex;
use std::thread;

use hush_core::*;
use uuid::Uuid;

fn vault(path: &Path, author: &str) -> Mutex<Vault> {
    let mut v = Vault::create(
        path,
        CreateOptions { name: author.into(), credentials: None, kdf: KdfParams::insecure_fast(), author: author.into() },
    )
    .unwrap();
    v.set_sync_enabled(true).unwrap();
    let addr = format!("{}.onion", author.chars().cycle().take(56).collect::<String>().replace(|c: char| !c.is_ascii_lowercase(), "a"));
    v.set_onion_address(&addr).unwrap();
    Mutex::new(v)
}

fn session(client: &Mutex<Vault>, server: &Mutex<Vault>, ask: Ask, at: Door) -> (Result<Option<Received>>, Result<Option<Received>>) {
    let (a, b) = UnixStream::pair().unwrap();
    thread::scope(|s| {
        let srv = s.spawn(|| serve_peer_at(server, b, at));
        let cli = sync_with(client, a, ask);
        (cli, srv.join().unwrap())
    })
}

/// A link into `inv`: (address it names, token).
fn link(v: &Mutex<Vault>, inv: Uuid) -> (String, String) {
    let code = v.lock().unwrap().invite(inv).unwrap();
    parse_invite(&code).unwrap()
}

#[test]
fn each_investigation_has_its_own_key_and_address() {
    let dir = tempfile::tempdir().unwrap();
    let renard = vault(&dir.path().join("renard.hush"), "renard");
    let hibou = vault(&dir.path().join("hibou.hush"), "hibou");
    let (one, two) = {
        let mut v = renard.lock().unwrap();
        (v.create_investigation("Un").unwrap(), v.create_investigation("Deux").unwrap())
    };
    let (addr1, t1) = link(&renard, one);
    let (addr2, t2) = link(&renard, two);
    let vault_addr = renard.lock().unwrap().sync_info().address.unwrap();
    assert_ne!(addr1, addr2);
    assert!(addr1 != vault_addr && addr2 != vault_addr, "a link never names the vault's address");
    assert_eq!(addr1.len(), 62);

    session(&hibou, &renard, Ask::Join(t1), Door::Investigation(one)).0.unwrap();
    session(&hibou, &renard, Ask::Join(t2), Door::Investigation(two)).0.unwrap();
    let mut r = renard.lock().unwrap();
    let mut h = hibou.lock().unwrap();
    // nobody can tell, from the keys, that the same people are in both
    let (h1, h2) = (h.key_for(one).unwrap(), h.key_for(two).unwrap());
    let (r1, r2) = (r.key_for(one).unwrap(), r.key_for(two).unwrap());
    assert!(h1 != h2 && r1 != r2);
    assert!(h1 != h.my_key().unwrap() && r1 != r.my_key().unwrap());
    assert!(r.governance(one).unwrap().role(&h1).is_some());
    assert!(r.governance(two).unwrap().role(&h1).is_none());
    // the versions are signed with the investigation's key
    assert!(h.history(one).unwrap().iter().all(|v| v.signer.as_deref() == Some(r1.as_str()) && v.trust == Trust::Verified));
    // a name for one investigation only
    h.set_persona_name(one, Some("chouette".into())).unwrap();
    assert_eq!(h.identity_for(one).unwrap().name, "chouette");
    assert_eq!(h.identity_for(two).unwrap().name, "hibou");
    // both investigations have other members now: one address each to open
    let doors: Vec<Uuid> = r.doors().unwrap().into_iter().map(|(i, _)| i).collect();
    assert!(doors.contains(&one) && doors.contains(&two));
}

#[test]
fn an_address_answers_for_its_own_investigation_only() {
    let dir = tempfile::tempdir().unwrap();
    let renard = vault(&dir.path().join("renard.hush"), "renard");
    let hibou = vault(&dir.path().join("hibou.hush"), "hibou");
    let (one, two) = {
        let mut v = renard.lock().unwrap();
        (v.create_investigation("Un").unwrap(), v.create_investigation("Deux").unwrap())
    };
    let (_, t1) = link(&renard, one);
    // the link of one, at the address of two (or the vault's): nothing
    let (cli, _) = session(&hibou, &renard, Ask::Join(t1.clone()), Door::Investigation(two));
    assert!(matches!(&cli, Err(Error::Refused(m)) if m == "Ce lien n'est plus valable"), "{cli:?}");
    let (cli, _) = session(&hibou, &renard, Ask::Join(t1.clone()), Door::Vault);
    assert!(matches!(cli, Err(Error::Refused(_))));
    session(&hibou, &renard, Ask::Join(t1), Door::Investigation(one)).0.unwrap();
    // a member of one asks for it at two's address, or at the vault's: refused
    assert!(matches!(session(&hibou, &renard, Ask::Investigation(one), Door::Investigation(two)).0, Err(Error::Refused(_))));
    assert!(matches!(session(&hibou, &renard, Ask::Investigation(one), Door::Vault).0, Err(Error::Refused(_))));
    assert!(session(&hibou, &renard, Ask::Investigation(one), Door::Investigation(one)).0.is_ok());
    // an investigation nobody else is in has no address to open
    let doors: Vec<Uuid> = renard.lock().unwrap().doors().unwrap().into_iter().map(|(i, _)| i).collect();
    assert_eq!(doors, vec![one]);
}

#[test]
fn onion_addresses_follow_the_v3_format() {
    // checked against Tor's own code in hush-net; here, the shape
    let a = onion_address(&[7; 32]);
    assert_eq!(a.len(), 62);
    assert!(a.ends_with("d.onion"), "the version byte 3 ends every v3 address in d: {a}");
    assert!(a[..56].bytes().all(|b| b.is_ascii_lowercase() || (b'2'..=b'7').contains(&b)));
    assert_ne!(a, onion_address(&[8; 32]));
}
