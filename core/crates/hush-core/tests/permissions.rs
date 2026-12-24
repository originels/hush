//! Roles, invitation links and signed decisions (docs/PERMISSIONS.md).

use std::os::unix::net::UnixStream;
use std::path::Path;
use std::sync::Mutex;
use std::thread;

use base64::Engine;
use chrono::{DateTime, Duration, Utc};
use ed25519_dalek::{Signer, SigningKey};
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

fn session_pw(client: &Mutex<Vault>, server: &Mutex<Vault>, ask: Ask, pw: Option<&str>) -> (Result<Option<Received>>, Result<Option<Received>>) {
    let (a, b) = UnixStream::pair().unwrap();
    let at = door(server, &ask);
    thread::scope(|s| {
        let srv = s.spawn(|| serve_peer_at(server, b, at));
        let cli = sync_with_password(client, a, ask, pw.map(String::from));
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

fn session(client: &Mutex<Vault>, server: &Mutex<Vault>, ask: Ask) -> (Result<Option<Received>>, Result<Option<Received>>) {
    session_pw(client, server, ask, None)
}

/// renard's investigation, and a link into it.
fn setup(dir: &Path, o: LinkOptions) -> (Mutex<Vault>, Uuid, String) {
    let renard = vault(&dir.join("renard.hush"), "renard");
    let (inv, token) = {
        let mut v = renard.lock().unwrap();
        let inv = v.create_investigation("Hébergeur").unwrap();
        v.add_item(inv, NewItem::entity("domain", "exemple.com")).unwrap();
        v.save().unwrap();
        let id = v.create_link(inv, o).unwrap();
        let code = v.links(inv).into_iter().find(|l| l.id == id).unwrap().code.unwrap();
        (inv, parse_invite(&code).unwrap().1)
    };
    (renard, inv, token)
}

fn key(v: &Mutex<Vault>, inv: Uuid) -> String {
    v.lock().unwrap().identity_for(inv).unwrap().key
}

fn refused(r: &Result<Option<Received>>, msg: &str) -> bool {
    matches!(r, Err(Error::Refused(m)) if m.contains(msg))
}

#[test]
fn a_new_investigation_belongs_to_its_author() {
    let dir = tempfile::tempdir().unwrap();
    let renard = vault(&dir.path().join("r.hush"), "renard");
    let mut v = renard.lock().unwrap();
    let inv = v.create_investigation("x").unwrap();
    let g = v.governance(inv).unwrap();
    assert!(!g.implicit && !g.open);
    assert_eq!(g.owner, v.key_for(inv));
    assert_ne!(v.key_for(inv), v.my_key(), "its own key, not the vault's");
    assert_eq!(v.my_role(inv).unwrap(), Some(Role::Owner));
    assert_eq!(v.decisions(inv).unwrap().len(), 1);
}

#[test]
fn a_reader_reads_and_a_writer_does_not_rename() {
    let dir = tempfile::tempdir().unwrap();
    let (renard, inv, token) = setup(dir.path(), LinkOptions { role: Role::Reader, ..Default::default() });
    let hibou = vault(&dir.path().join("hibou.hush"), "hibou");
    session(&hibou, &renard, Ask::Join(token)).0.unwrap();
    {
        let mut h = hibou.lock().unwrap();
        assert_eq!(h.my_role(inv).unwrap(), Some(Role::Reader));
        assert_eq!(h.items(inv).unwrap().len(), 1, "a reader reads");
        assert!(matches!(h.add_item(inv, NewItem::text("x", "y")), Err(Error::Refused(_))));
        assert!(matches!(h.set_investigation(inv, Some("autre".into()), None, None, None), Err(Error::Refused(_))));
        assert!(matches!(h.exclude(inv, &key(&renard, inv)), Err(Error::Refused(_))));
    }
    // news still reach the reader
    {
        let mut r = renard.lock().unwrap();
        r.add_item(inv, NewItem::text("nouveau", "z")).unwrap();
        r.save().unwrap();
    }
    session(&hibou, &renard, Ask::Investigation(inv)).0.unwrap();
    assert_eq!(hibou.lock().unwrap().items(inv).unwrap().len(), 2);

    // a writer writes, but renaming is for admins
    let hk = key(&hibou, inv);
    renard.lock().unwrap().set_role(inv, &hk, Role::Writer).unwrap();
    session(&hibou, &renard, Ask::Investigation(inv)).0.unwrap();
    let mut h = hibou.lock().unwrap();
    assert_eq!(h.my_role(inv).unwrap(), Some(Role::Writer));
    h.add_item(inv, NewItem::text("de hibou", "w")).unwrap();
    assert!(matches!(h.set_investigation(inv, Some("autre".into()), None, None, None), Err(Error::Refused(_))));
    h.set_investigation(inv, None, None, Some("résumé".into()), None).unwrap();
}

#[test]
fn a_link_locks_after_five_wrong_passwords() {
    let dir = tempfile::tempdir().unwrap();
    let (renard, inv, token) = setup(dir.path(), LinkOptions { password: Some("sésame".into()), max_uses: 5, ..Default::default() });
    let x = vault(&dir.path().join("x.hush"), "inconnu");
    assert!(refused(&session(&x, &renard, Ask::Join(token.clone())).0, "mot de passe incorrect"), "no password");
    for _ in 0..3 {
        assert!(refused(&session_pw(&x, &renard, Ask::Join(token.clone()), Some("faux")).0, "mot de passe incorrect"));
    }
    // the fifth: locked, and the guard is told
    assert!(refused(&session_pw(&x, &renard, Ask::Join(token.clone()), Some("faux")).0, "Ce lien n'est plus valable"));
    assert!(refused(&session_pw(&x, &renard, Ask::Join(token.clone()), Some("sésame")).0, "Ce lien n'est plus valable"));
    let id = {
        let r = renard.lock().unwrap();
        assert_eq!(r.alerts().len(), 1);
        let l = &r.links(inv)[0];
        assert!(l.locked && !l.valid && l.has_password);
        l.id.clone()
    };
    renard.lock().unwrap().unlock_link(&id).unwrap();
    session_pw(&x, &renard, Ask::Join(token), Some(" sésame ")).0.unwrap();
    assert!(x.lock().unwrap().investigations().iter().any(|i| i.uuid == inv));
}

#[test]
fn full_expired_and_revoked_links_let_nobody_in() {
    let dir = tempfile::tempdir().unwrap();
    let (renard, inv, token) = setup(dir.path(), LinkOptions { max_uses: 2, days: 3, ..Default::default() });
    let names = ["a", "b", "c"];
    let vs: Vec<Mutex<Vault>> = names.iter().map(|n| vault(&dir.path().join(format!("{n}.hush")), &format!("membre{n}"))).collect();
    session(&vs[0], &renard, Ask::Join(token.clone())).0.unwrap();
    session(&vs[1], &renard, Ask::Join(token.clone())).0.unwrap();
    assert!(refused(&session(&vs[2], &renard, Ask::Join(token.clone())).0, "Ce lien n'est plus valable"), "full");
    assert_eq!(renard.lock().unwrap().links(inv)[0].uses, 2);

    // expired
    let id = renard.lock().unwrap().create_link(inv, LinkOptions { days: 1, ..Default::default() }).unwrap();
    let code = renard.lock().unwrap().links(inv).into_iter().find(|l| l.id == id).unwrap().code.unwrap();
    let t2 = parse_invite(&code).unwrap().1;
    renard.lock().unwrap().set_clock(Some(Utc::now() + Duration::days(2)));
    assert!(refused(&session(&vs[2], &renard, Ask::Join(t2.clone())).0, "Ce lien n'est plus valable"), "expired");
    renard.lock().unwrap().set_clock(None);

    // revoked
    renard.lock().unwrap().revoke_link(&id).unwrap();
    assert!(refused(&session(&vs[2], &renard, Ask::Join(t2)).0, "Ce lien n'est plus valable"), "revoked");
    assert!(vs[2].lock().unwrap().investigations().is_empty());
}

#[test]
fn the_waiting_room_holds_people_until_someone_lets_them_in() {
    let dir = tempfile::tempdir().unwrap();
    let (renard, inv, token) = setup(dir.path(), LinkOptions { waiting_room: true, role: Role::Reader, ..Default::default() });
    let hibou = vault(&dir.path().join("hibou.hush"), "hibou");
    let (cli, _) = session(&hibou, &renard, Ask::Join(token.clone()));
    assert!(matches!(cli, Err(Error::Waiting(_))), "{cli:?}");
    assert!(hibou.lock().unwrap().investigations().is_empty(), "nothing before being let in");
    let req = renard.lock().unwrap().requests(inv);
    assert_eq!(req.len(), 1);
    assert_eq!(req[0].name, "hibou");
    // knocking again does not make a second request
    let _ = session(&hibou, &renard, Ask::Join(token.clone()));
    assert_eq!(renard.lock().unwrap().requests(inv).len(), 1);

    renard.lock().unwrap().accept_request(&req[0].link, &req[0].key).unwrap();
    session(&hibou, &renard, Ask::Join(token)).0.unwrap();
    let mut h = hibou.lock().unwrap();
    assert_eq!(h.my_role(inv).unwrap(), Some(Role::Reader));
    assert_eq!(h.items(inv).unwrap().len(), 1);
}

#[test]
fn an_excluded_member_gets_nothing_new() {
    let dir = tempfile::tempdir().unwrap();
    let (renard, inv, token) = setup(dir.path(), LinkOptions::default());
    let hibou = vault(&dir.path().join("hibou.hush"), "hibou");
    session(&hibou, &renard, Ask::Join(token)).0.unwrap();
    let hk = key(&hibou, inv);
    renard.lock().unwrap().exclude(inv, &hk).unwrap();
    {
        let mut r = renard.lock().unwrap();
        r.add_item(inv, NewItem::text("après", "secret")).unwrap();
        r.save().unwrap();
        assert!(r.peers(inv).unwrap().is_empty(), "hibou is no longer a peer");
        assert!(r.governance(inv).unwrap().excluded.contains(&hk));
    }
    let (cli, srv) = session(&hibou, &renard, Ask::Investigation(inv));
    assert!(refused(&cli, "pas partie"), "{cli:?}");
    assert!(refused(&srv, "pas partie"));
    assert_eq!(hibou.lock().unwrap().items(inv).unwrap().len(), 1, "nothing new reached hibou");
}

#[test]
fn a_copy_by_file_is_ones_own_and_ownership_can_be_handed_over() {
    let dir = tempfile::tempdir().unwrap();
    let (renard, inv, token) = setup(dir.path(), LinkOptions::default());
    let hibou = vault(&dir.path().join("hibou.hush"), "hibou");
    session(&hibou, &renard, Ask::Join(token)).0.unwrap();
    // a stranger who got a copy by file writes in it and sends it back
    let p = dir.path().join("copie.hush");
    let code = renard.lock().unwrap().share(inv, &p, KdfParams::insecure_fast()).unwrap();
    let mut x = Vault::create(
        &dir.path().join("x.hush"),
        CreateOptions { name: "x".into(), credentials: None, kdf: KdfParams::insecure_fast(), author: "x".into() },
    )
    .unwrap();
    let copy = x.receive(&p, &code).unwrap()[0].investigation;
    x.add_item(copy, NewItem::text("faux", "x")).unwrap();
    let back = dir.path().join("retour.hush");
    let code = x.share(copy, &back, KdfParams::insecure_fast()).unwrap();
    let before = renard.lock().unwrap().history(inv).unwrap().len();
    let got = renard.lock().unwrap().receive(&back, &code).unwrap();
    assert!(got[0].copy && got[0].investigation != inv, "it never goes into the original by itself");
    assert_eq!(renard.lock().unwrap().history(inv).unwrap().len(), before);
    // ownership: renard hands it to hibou
    let hk = key(&hibou, inv);
    let mut r = renard.lock().unwrap();
    r.transfer(inv, &hk).unwrap();
    let g = r.governance(inv).unwrap();
    assert_eq!(g.owner.as_deref(), Some(hk.as_str()));
    assert_eq!(r.my_role(inv).unwrap(), Some(Role::Admin));
    assert!(matches!(r.set_two_admins(inv, true), Err(Error::Refused(_))), "only the owner sets the rules");
    assert!(r.leave(inv).is_ok(), "an admin may leave");
    assert_eq!(r.my_role(inv).unwrap(), None);
    assert!(matches!(r.add_item(inv, NewItem::text("x", "y")), Err(Error::Refused(_))));
}

// ── replaying decisions made by hand ─────────────────────────────────────────

struct P {
    sk: SigningKey,
    key: String,
}

fn person(seed: u8) -> P {
    let sk = SigningKey::from_bytes(&[seed; 32]);
    let key = hush_core::id::hex(sk.verifying_key().as_bytes());
    P { sk, key }
}

fn sign(p: &P, inv: Uuid, prev: &[&String], date: DateTime<Utc>, act: Act) -> (String, Decision) {
    let mut d = Decision { investigation: inv, prev: prev.iter().map(|s| s.to_string()).collect(), signer: p.key.clone(), date, act, sig: String::new(), raw_act: None, extra: Default::default() };
    let id = decision_id(&d);
    d.sig = base64::engine::general_purpose::STANDARD.encode(p.sk.sign(id.as_bytes()).to_bytes());
    (id, d)
}

fn seat(p: &P, role: Role) -> Seat {
    Seat { key: p.key.clone(), name: String::new(), role }
}

#[test]
fn a_backdated_decision_does_not_count() {
    let inv = Uuid::new_v4();
    let (o, w) = (person(1), person(2));
    let t0 = Utc::now();
    let (g, dg) = sign(&o, inv, &[], t0, Act::Genesis { members: vec![seat(&o, Role::Owner)] });
    let (a, da) = sign(&o, inv, &[&g], t0 + Duration::hours(1), Act::Admit { key: w.key.clone(), name: "w".into(), role: Role::Writer, link: None });
    let (b, db) = sign(&o, inv, &[&a], t0 - Duration::hours(1), Act::SetRole { key: w.key.clone(), role: Role::Admin });
    let (c, dc) = sign(&o, inv, &[&b], t0 + Duration::hours(2), Act::Alive);
    let gov = replay(inv, &[dg, da, db, dc], &[], Utc::now());
    assert!(gov.rejected.contains(&b));
    assert!(gov.waiting.contains(&c), "what follows a bad decision waits");
    assert_eq!(gov.role(&w.key), Some(Role::Writer));
    // a forged signature is not even considered
    let (_, mut forged) = sign(&w, inv, &[&a], t0 + Duration::hours(3), Act::Transfer { key: w.key.clone() });
    forged.signer = o.key.clone();
    let gov = replay(inv, &[forged], &[], Utc::now());
    assert_eq!(gov.applied.len(), 0);
}

#[test]
fn what_an_admin_did_in_parallel_with_being_excluded_is_annulled() {
    let inv = Uuid::new_v4();
    let (o, a, b, z) = (person(1), person(2), person(3), person(4));
    let t = Utc::now();
    let (g, dg) = sign(&o, inv, &[], t, Act::Genesis { members: vec![seat(&o, Role::Owner), seat(&a, Role::Admin), seat(&b, Role::Admin)] });
    // b admits someone; the owner, having seen that, excludes a
    let (b1, db1) = sign(&b, inv, &[&g], t, Act::Admit { key: person(5).key, name: "y".into(), role: Role::Reader, link: None });
    let (e, de) = sign(&o, inv, &[&b1], t, Act::SetRole { key: a.key.clone(), role: Role::Reader });
    // meanwhile, offline, a lets z in as a writer, without knowing
    let (a1, da1) = sign(&a, inv, &[&g], t, Act::Admit { key: z.key.clone(), name: "z".into(), role: Role::Writer, link: None });
    let gov = replay(inv, &[dg, db1, de, da1], &[], Utc::now());
    assert_eq!(gov.role(&a.key), Some(Role::Reader));
    assert_eq!(gov.role(&z.key), None, "z came in through a, who was being demoted");
    assert!(gov.rejected.contains(&a1) && gov.applied.contains(&e));
}

#[test]
fn a_successor_claims_and_the_owner_can_still_say_no() {
    let inv = Uuid::new_v4();
    let (o, s) = (person(1), person(2));
    let t0 = Utc::now();
    let (g, dg) = sign(&o, inv, &[], t0, Act::Genesis { members: vec![seat(&o, Role::Owner), seat(&s, Role::Writer)] });
    let (su, dsu) = sign(&o, inv, &[&g], t0, Act::Successor { key: Some(s.key.clone()), days: 30 });
    // too early: the owner spoke 10 days ago
    let (early, de) = sign(&s, inv, &[&su], t0 + Duration::days(10), Act::Claim);
    let gov = replay(inv, &[dg.clone(), dsu.clone(), de], &[], t0 + Duration::days(40));
    assert!(gov.rejected.contains(&early));
    assert_eq!(gov.owner.as_deref(), Some(o.key.as_str()));

    let (c, dc) = sign(&s, inv, &[&su], t0 + Duration::days(31), Act::Claim);
    let base = vec![dg, dsu, dc];
    let gov = replay(inv, &base, &[], t0 + Duration::days(33));
    assert!(gov.claim.is_some(), "claimed, waiting a week");
    assert_eq!(gov.owner.as_deref(), Some(o.key.as_str()));
    let gov = replay(inv, &base, &[], t0 + Duration::days(39));
    assert_eq!(gov.owner.as_deref(), Some(s.key.as_str()), "the week passed: it is the successor's");
    assert_eq!(gov.role(&o.key), Some(Role::Admin));

    // the owner shows up during the week: the claim falls
    let (_, alive) = sign(&o, inv, &[&c], t0 + Duration::days(34), Act::Alive);
    let mut with = base.clone();
    with.push(alive);
    let gov = replay(inv, &with, &[], t0 + Duration::days(60));
    assert!(gov.claim.is_none());
    assert_eq!(gov.owner.as_deref(), Some(o.key.as_str()));
}

#[test]
fn with_two_admins_an_exclusion_waits_for_a_second_one() {
    let inv = Uuid::new_v4();
    let (o, a1, a2, w) = (person(1), person(2), person(3), person(4));
    let t = Utc::now();
    let (g, dg) = sign(&o, inv, &[], t, Act::Genesis {
        members: vec![seat(&o, Role::Owner), seat(&a1, Role::Admin), seat(&a2, Role::Admin), seat(&w, Role::Writer)],
    });
    let (p, dp) = sign(&o, inv, &[&g], t, Act::Policy { two_admins: true });
    let (x, dx) = sign(&a1, inv, &[&p], t, Act::Exclude { key: w.key.clone() });
    let gov = replay(inv, &[dg.clone(), dp.clone(), dx.clone()], &[], Utc::now());
    assert_eq!(gov.role(&w.key), Some(Role::Writer), "still in");
    assert_eq!(gov.pending.len(), 1);
    // the same admin cannot approve their own exclusion
    let (own, down) = sign(&a1, inv, &[&x], t, Act::Approve { decision: x.clone() });
    let gov = replay(inv, &[dg.clone(), dp.clone(), dx.clone(), down], &[], Utc::now());
    assert!(gov.rejected.contains(&own));
    let (_, dok) = sign(&a2, inv, &[&x], t, Act::Approve { decision: x.clone() });
    let gov = replay(inv, &[dg, dp, dx, dok], &[], Utc::now());
    assert_eq!(gov.role(&w.key), None);
    assert!(gov.excluded.contains(&w.key));
}

#[test]
fn investigations_from_before_roles_get_them_from_their_history() {
    let inv = Uuid::new_v4();
    let (o, w, x) = (person(1), person(2), person(3));
    let seats = vec![seat(&o, Role::Owner), seat(&w, Role::Writer)];
    let gov = replay(inv, &[], &seats, Utc::now());
    assert!(gov.implicit && !gov.open);
    assert_eq!(gov.owner.as_deref(), Some(o.key.as_str()));
    assert_eq!(gov.role(&w.key), Some(Role::Writer));
    // decisions made since then build on it
    let (_, d) = sign(&o, inv, &[], Utc::now(), Act::Admit { key: x.key.clone(), name: "x".into(), role: Role::Reader, link: None });
    let (_, bad) = sign(&w, inv, &[], Utc::now(), Act::Exclude { key: o.key.clone() });
    let gov = replay(inv, &[d, bad], &seats, Utc::now());
    assert_eq!(gov.role(&x.key), Some(Role::Reader));
    assert_eq!(gov.owner.as_deref(), Some(o.key.as_str()));
    // nobody at all: nothing is checked
    assert!(replay(inv, &[], &[], Utc::now()).open);
}

#[test]
fn the_members_page_and_the_decisions_read_well() {
    let dir = tempfile::tempdir().unwrap();
    let (renard, inv, token) = setup(dir.path(), LinkOptions { role: Role::Reader, ..Default::default() });
    let hibou = vault(&dir.path().join("hibou.hush"), "hibou");
    session(&hibou, &renard, Ask::Join(token)).0.unwrap();
    let hk = key(&hibou, inv);
    let mut r = renard.lock().unwrap();
    // by name, by fingerprint, by the start of the key
    assert_eq!(r.resolve_member(inv, "HIBOU").unwrap(), hk);
    assert_eq!(r.resolve_member(inv, &fingerprint(&hk).to_lowercase()).unwrap(), hk);
    assert_eq!(r.resolve_member(inv, &hk[..10]).unwrap(), hk);
    assert!(r.resolve_member(inv, "loutre").is_err());
    r.set_successor(inv, Some(&hk), 30).unwrap();
    r.exclude(inv, &hk).unwrap();
    let m = r.members_view(inv).unwrap();
    assert_eq!(m.my_role, Some(Role::Owner));
    assert_eq!(m.members[0].role, Some(Role::Owner));
    assert!(m.members[0].me);
    let h = m.members.iter().find(|x| x.key == hk).unwrap();
    assert_eq!((h.name.as_str(), h.role, h.status), ("hibou", None, "excluded"));
    assert!(m.successor.is_none(), "an excluded successor is no successor");
    let log = r.decision_log(inv).unwrap();
    assert_eq!(log.len(), 4);
    assert!(matches!(log[0].act, Act::Exclude { .. }), "newest first");
    assert!(matches!(log[3].act, Act::Genesis { .. }));
    assert!(log.iter().all(|d| d.state == "applied" && d.signer_name == "renard"));
}
