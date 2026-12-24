//! Manual mode: drafts stay here, only what was sent leaves, and what comes waits.

use std::os::unix::net::UnixStream;
use std::path::Path;
use std::sync::Mutex;
use std::thread;

use hush_core::*;
use uuid::Uuid;

type V = Mutex<Vault>;

fn vault(dir: &Path, author: &str, plain: bool) -> V {
    let mut v = Vault::create(
        &dir.join(format!("{author}.hush")),
        CreateOptions {
            name: format!("coffre de {author}"),
            credentials: (!plain).then(|| Credentials::password("pw")),
            kdf: KdfParams::insecure_fast(),
            author: author.into(),
        },
    )
    .unwrap();
    v.set_sync_enabled(true).unwrap();
    Mutex::new(v)
}

fn session(client: &V, server: &V, ask: Ask, at: Uuid) -> Option<Received> {
    let (a, b) = UnixStream::pair().unwrap();
    thread::scope(|s| {
        let srv = s.spawn(|| serve_peer_at(server, b, Door::Investigation(at)));
        let cli = sync_with(client, a, ask);
        srv.join().unwrap().unwrap();
        cli.unwrap()
    })
}

fn sync(client: &V, server: &V, inv: Uuid) -> Option<Received> {
    session(client, server, Ask::Investigation(inv), inv)
}

/// Two vaults with the same investigation, the first one in manual mode.
fn pair(dir: &Path) -> (V, V, Uuid) {
    let (a, b) = (vault(dir, "renard", false), vault(dir, "hibou", true));
    let inv = a.lock().unwrap().create_investigation("Hébergeur").unwrap();
    a.lock().unwrap().save().unwrap();
    let token = parse_invite(&a.lock().unwrap().invite_for_tests(inv)).unwrap().1;
    session(&b, &a, Ask::Join(token), inv);
    a.lock().unwrap().set_manual(inv, true).unwrap();
    (a, b, inv)
}

trait Invite {
    fn invite_for_tests(&mut self, inv: Uuid) -> String;
}

impl Invite for Vault {
    fn invite_for_tests(&mut self, inv: Uuid) -> String {
        self.set_onion_address(&format!("{}.onion", "a".repeat(56))).unwrap();
        self.invite(inv).unwrap()
    }
}

fn add(v: &V, inv: Uuid, title: &str) -> Uuid {
    let mut v = v.lock().unwrap();
    let u = v.add_item(inv, NewItem::text(title, "corps")).unwrap();
    v.save().unwrap();
    u
}

fn titles(v: &V, inv: Uuid) -> Vec<String> {
    let mut t: Vec<String> = v.lock().unwrap().items(inv).unwrap().into_iter().map(|i| i.title).collect();
    t.sort();
    t
}

fn status(v: &V, inv: Uuid) -> ManualStatus {
    v.lock().unwrap().manual_status(inv).unwrap()
}

/// Every object of a plain vault file, inflated: nothing can hide in it.
fn holds(v: &V, inv: Uuid, text: &str) -> bool {
    let mut v = v.lock().unwrap();
    let mut todo = vec![v.investigations().iter().find(|i| i.uuid == inv).unwrap().head];
    let mut seen = std::collections::HashSet::new();
    while let Some(id) = todo.pop() {
        if !seen.insert(id) {
            continue;
        }
        let t = v.tree_at(inv, id).unwrap();
        if serde_json::to_string(&t).unwrap().contains(text) {
            return true;
        }
        for id in t.items.values().chain(t.trash.values()) {
            if serde_json::to_string(&v.item_object(*id).unwrap()).unwrap().contains(text) {
                return true;
            }
        }
        todo.extend(v.parents_of(id).unwrap());
    }
    false
}

#[test]
fn a_draft_stays_here_until_it_is_validated_and_sent() {
    let dir = tempfile::tempdir().unwrap();
    let (a, b, inv) = pair(dir.path());
    add(&a, inv, "piste");
    assert_eq!(status(&a, inv).pending, 1);
    sync(&a, &b, inv);
    sync(&b, &a, inv);
    assert!(titles(&b, inv).is_empty(), "a draft does not leave, whoever starts");

    a.lock().unwrap().validate(inv, "Première piste").unwrap();
    let s = status(&a, inv);
    assert_eq!((s.pending, s.to_send.len()), (0, 1));
    assert_eq!(s.to_send[0].message, "Première piste");
    sync(&b, &a, inv);
    assert!(titles(&b, inv).is_empty(), "validated is not sent");

    assert_eq!(a.lock().unwrap().publish(inv).unwrap(), 1);
    assert!(status(&a, inv).to_send.is_empty());
    sync(&b, &a, inv);
    assert_eq!(titles(&b, inv), ["piste"]);
    let h = b.lock().unwrap().history(inv).unwrap();
    let c = h.iter().find(|v| v.message == "Première piste").expect("the message arrives");
    assert_eq!(c.trust, Trust::Verified);
}

#[test]
fn what_was_written_then_removed_never_leaves() {
    let dir = tempfile::tempdir().unwrap();
    let (a, b, inv) = pair(dir.path());
    let kept = add(&a, inv, "visible");
    let secret = add(&a, inv, "SECRET-1");
    {
        let mut v = a.lock().unwrap();
        v.link(inv, kept, secret, "SECRET-2").unwrap();
        v.update_item(inv, kept, |i| i.text = Some("SECRET-3".into())).unwrap();
        v.save().unwrap();
        v.update_item(inv, kept, |i| i.text = Some("propre".into())).unwrap();
        v.delete_item(inv, secret).unwrap();
        v.set_investigation(inv, Some("SECRET-4".into()), None, None, None).unwrap();
        v.save().unwrap();
        v.set_investigation(inv, Some("Hébergeur".into()), None, None, None).unwrap();
        v.save().unwrap();
        v.validate(inv, "propre").unwrap();
        v.publish(inv).unwrap();
        // and one more draft, title included, after sending
        v.set_investigation(inv, Some("SECRET-5".into()), None, None, None).unwrap();
        v.save().unwrap();
    }
    sync(&b, &a, inv);
    sync(&a, &b, inv);
    assert_eq!(titles(&b, inv), ["visible"]);
    assert!(holds(&a, inv, "SECRET-5"), "the search does find what is there");
    assert!(!holds(&b, inv, "SECRET"));
    assert_eq!(b.lock().unwrap().investigations()[0].title, "Hébergeur");
    // it is still in this side's trash, and does not count as something to validate
    assert_eq!(a.lock().unwrap().trash(inv).unwrap().len(), 1);
    a.lock().unwrap().set_investigation(inv, Some("Hébergeur".into()), None, None, None).unwrap();
    assert_eq!(status(&a, inv).pending, 0);
}

#[test]
fn an_item_changed_then_deleted_leaves_as_it_was() {
    let dir = tempfile::tempdir().unwrap();
    let (a, b, inv) = pair(dir.path());
    let u = add(&a, inv, "note");
    let mut v = a.lock().unwrap();
    v.validate(inv, "1").unwrap();
    v.update_item(inv, u, |i| i.text = Some("SECRET".into())).unwrap();
    v.save().unwrap();
    v.delete_item(inv, u).unwrap();
    v.validate(inv, "2").unwrap();
    v.publish(inv).unwrap();
    drop(v);
    sync(&b, &a, inv);
    assert!(titles(&b, inv).is_empty());
    assert_eq!(b.lock().unwrap().trash(inv).unwrap().len(), 1);
    assert!(!holds(&b, inv, "SECRET"));
}

#[test]
fn a_shared_file_and_a_new_member_get_no_draft() {
    let dir = tempfile::tempdir().unwrap();
    let (a, _b, inv) = pair(dir.path());
    add(&a, inv, "validé");
    a.lock().unwrap().validate(inv, "ok").unwrap();
    a.lock().unwrap().publish(inv).unwrap();
    add(&a, inv, "SECRET");

    let p = dir.path().join("p.hush");
    let code = a.lock().unwrap().share(inv, &p, KdfParams::insecure_fast()).unwrap();
    let c = vault(dir.path(), "loutre", true);
    let copy = c.lock().unwrap().receive(&p, &code).unwrap()[0].investigation;
    assert_eq!(titles(&c, copy), ["validé"]);
    assert!(!holds(&c, copy, "SECRET"));

    let d = vault(dir.path(), "martre", true);
    let token = parse_invite(&a.lock().unwrap().invite_for_tests(inv)).unwrap().1;
    session(&d, &a, Ask::Join(token), inv);
    assert_eq!(titles(&d, inv), ["validé"]);
    assert!(!holds(&d, inv, "SECRET"));
    // the newcomer is in the list others get, without anything to validate
    assert!(d.lock().unwrap().investigation(inv).unwrap().members.iter().any(|m| m.name == "martre"));
    let s = status(&a, inv);
    assert_eq!((s.pending, s.to_send.len()), (1, 0));
}

#[test]
fn what_comes_waits_then_goes_under_the_drafts() {
    let dir = tempfile::tempdir().unwrap();
    let (a, b, inv) = pair(dir.path());
    add(&a, inv, "validé ici");
    a.lock().unwrap().validate(inv, "le mien").unwrap();
    add(&a, inv, "brouillon");
    add(&b, inv, "de hibou");

    let r = sync(&a, &b, inv).unwrap();
    assert_eq!((r.outcome, r.added), (Outcome::Held, 1));
    assert_eq!(titles(&a, inv), ["brouillon", "validé ici"], "nothing moves before it is taken in");
    sync(&b, &a, inv);
    let s = status(&a, inv);
    assert_eq!(s.incoming.len(), 1, "the same thing twice waits once");
    assert_eq!(s.incoming[0].versions[0].author, "hibou");
    assert_eq!(s.incoming[0].diff.added[0].title, "de hibou");

    let got = a.lock().unwrap().accept_incoming(inv).unwrap();
    assert_eq!((got.len(), got[0].added, got[0].conflicts), (1, 1, 0));
    assert_eq!(titles(&a, inv), ["brouillon", "de hibou", "validé ici"]);
    let s = status(&a, inv);
    assert_eq!((s.pending, s.to_send.len(), s.incoming.len()), (1, 1, 0));
    assert_eq!(s.drafts.added[0].title, "brouillon");
    assert_eq!(s.to_send[0].message, "le mien");

    a.lock().unwrap().publish(inv).unwrap();
    sync(&b, &a, inv);
    assert_eq!(titles(&b, inv), ["de hibou", "validé ici"]);
}

#[test]
fn a_draft_and_a_received_change_of_the_same_thing_make_a_conflict_to_settle_first() {
    let dir = tempfile::tempdir().unwrap();
    let (a, b, inv) = pair(dir.path());
    let u = add(&a, inv, "note");
    a.lock().unwrap().validate(inv, "note").unwrap();
    a.lock().unwrap().publish(inv).unwrap();
    sync(&b, &a, inv);
    a.lock().unwrap().update_item(inv, u, |i| i.title = "à moi".into()).unwrap();
    b.lock().unwrap().update_item(inv, u, |i| i.title = "à lui".into()).unwrap();
    b.lock().unwrap().save().unwrap();
    sync(&a, &b, inv);
    let mut v = a.lock().unwrap();
    assert_eq!(v.accept_incoming(inv).unwrap()[0].conflicts, 1);
    assert!(v.validate(inv, "x").is_err(), "settle first");
    v.resolve_conflict(inv, u, false).unwrap();
    v.validate(inv, "le mien").unwrap();
    v.publish(inv).unwrap();
    drop(v);
    sync(&b, &a, inv);
    assert_eq!(titles(&b, inv), ["à moi"]);
    assert!(b.lock().unwrap().investigation(inv).unwrap().conflicts.is_empty());
}

#[test]
fn two_manual_vaults_settle_and_stop_merging() {
    let dir = tempfile::tempdir().unwrap();
    let (a, b, inv) = pair(dir.path());
    b.lock().unwrap().set_manual(inv, true).unwrap();
    for (v, t) in [(&a, "un"), (&b, "deux")] {
        add(v, inv, t);
        let mut v = v.lock().unwrap();
        v.validate(inv, t).unwrap();
        v.publish(inv).unwrap();
    }
    for _ in 0..3 {
        sync(&a, &b, inv);
        sync(&b, &a, inv);
        a.lock().unwrap().accept_incoming(inv).unwrap();
        b.lock().unwrap().accept_incoming(inv).unwrap();
    }
    assert_eq!(titles(&a, inv), ["deux", "un"]);
    assert_eq!(titles(&b, inv), ["deux", "un"]);
    let heads = |v: &V| v.lock().unwrap().investigations()[0].head;
    let before = (heads(&a), heads(&b));
    for _ in 0..3 {
        sync(&a, &b, inv);
        sync(&b, &a, inv);
    }
    assert_eq!(before, (heads(&a), heads(&b)), "nothing new: no new version");
    for v in [&a, &b] {
        let s = status(v, inv);
        assert_eq!((s.pending, s.to_send.len(), s.incoming.len()), (0, 0, 0));
    }
}

#[test]
fn back_to_automatic_sends_everything_without_the_drafts_history() {
    let dir = tempfile::tempdir().unwrap();
    let (a, b, inv) = pair(dir.path());
    let u = add(&a, inv, "SECRET");
    a.lock().unwrap().update_item(inv, u, |i| i.title = "fini".into()).unwrap();
    add(&b, inv, "de hibou");
    sync(&a, &b, inv);
    a.lock().unwrap().set_manual(inv, false).unwrap();
    assert!(!status(&a, inv).manual);
    assert_eq!(titles(&a, inv), ["de hibou", "fini"]);
    sync(&b, &a, inv);
    assert_eq!(titles(&b, inv), ["de hibou", "fini"]);
    assert!(!holds(&b, inv, "SECRET"));
}

#[test]
fn a_reader_takes_in_but_validates_nothing() {
    let dir = tempfile::tempdir().unwrap();
    let (a, b, inv) = pair(dir.path());
    let key = b.lock().unwrap().key_for(inv).unwrap();
    a.lock().unwrap().set_role(inv, &key, Role::Reader).unwrap();
    sync(&b, &a, inv);
    b.lock().unwrap().set_manual(inv, true).unwrap();
    add(&a, inv, "nouveau");
    a.lock().unwrap().validate(inv, "n").unwrap();
    a.lock().unwrap().publish(inv).unwrap();
    sync(&b, &a, inv);
    assert!(titles(&b, inv).is_empty());
    assert!(b.lock().unwrap().validate(inv, "x").is_err());
    b.lock().unwrap().accept_incoming(inv).unwrap();
    assert_eq!(titles(&b, inv), ["nouveau"]);
}

#[test]
fn the_marks_survive_closing_and_moving_a_card() {
    let dir = tempfile::tempdir().unwrap();
    let (a, b, inv) = pair(dir.path());
    let u = add(&a, inv, "carte");
    {
        let mut v = a.lock().unwrap();
        v.validate(inv, "carte").unwrap();
        v.move_card(inv, u, 1.0, 2.0).unwrap();
        v.save().unwrap();
        v.move_card(inv, u, 3.0, 4.0).unwrap();
        v.save().unwrap();
        let h = v.history(inv).unwrap();
        assert_eq!((h[0].stage, h[1].stage), (Some(Stage::Draft), Some(Stage::Ready)));
    }
    let path = a.lock().unwrap().path().to_path_buf();
    drop(a);
    let a = Mutex::new(Vault::open(&path, Unlock::Credentials(Credentials::password("pw")), "renard").unwrap());
    let s = status(&a, inv);
    assert_eq!((s.manual, s.pending, s.board_changed, s.to_send.len()), (true, 1, true, 1));
    sync(&b, &a, inv);
    assert!(titles(&b, inv).is_empty());
}
