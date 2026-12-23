//! What a newer version of Hush wrote and this one does not know must survive this one.
//!
//! The « newer version » is played by writing objects with fields that no struct here has.

use serde_json::{json, Value};
use uuid::Uuid;

use super::*;
use crate::crypto::KdfParams;

fn vault(path: &Path, author: &str) -> Vault {
    let o = CreateOptions { name: author.into(), credentials: None, kdf: KdfParams::insecure_fast(), author: author.into() };
    Vault::create(path, o).unwrap()
}

/// The current tree, as it is written in the file.
fn raw_tree(v: &mut Vault, inv: Uuid) -> Value {
    let head = v.root.investigations[&inv].head;
    let ver: Version = v.get_json(head, kind::VERSION).unwrap();
    v.get_json(ver.tree, kind::TREE).unwrap()
}

fn raw_item(v: &mut Vault, inv: Uuid, item: Uuid) -> Value {
    let id: Id = serde_json::from_value(raw_tree(v, inv)["items"][item.to_string()].clone()).unwrap();
    v.get_json(id, kind::ITEM).unwrap()
}

/// Writes a new signed version whose tree and item went through a newer Hush.
fn newer(v: &mut Vault, inv: Uuid, item: Uuid, on_tree: impl FnOnce(&mut Value), on_item: impl FnOnce(&mut Value)) {
    v.save().unwrap();
    let mut i = raw_item(v, inv, item);
    on_item(&mut i);
    let iid = v.put_json(Some(inv), kind::ITEM, &i).unwrap();
    let mut t = raw_tree(v, inv);
    t["items"][item.to_string()] = serde_json::to_value(iid).unwrap();
    on_tree(&mut t);
    let tree_id = v.put_json(Some(inv), kind::TREE, &t).unwrap();
    let mut version = Version {
        investigation: inv,
        tree: tree_id,
        parents: vec![v.root.investigations[&inv].head],
        author: v.author.clone(),
        date: Utc::now(),
        kind: VersionKind::Auto,
        message: String::new(),
        actions: vec![],
        digest: None,
        signer: None,
        signature: None,
        extra: Default::default(),
    };
    let tree: Tree = v.get_json(tree_id, kind::TREE).unwrap();
    v.sign_version(&mut version, &tree).unwrap();
    let vid = v.put_json(Some(inv), kind::VERSION, &version).unwrap();
    v.root.investigations.get_mut(&inv).unwrap().head = vid;
    v.work.remove(&inv);
    v.root_dirty = true;
    v.write_root().unwrap();
}

/// An investigation with two linked items, then the unknown fields of a newer version.
fn setup(dir: &Path) -> (Vault, Uuid, Uuid, Uuid) {
    let mut a = vault(&dir.join("a.hush"), "renard");
    let inv = a.create_investigation("Enquête").unwrap();
    let x = a.add_item(inv, NewItem::text("un", "1")).unwrap();
    let y = a.add_item(inv, NewItem::text("deux", "2")).unwrap();
    a.link(inv, x, y, "vers").unwrap();
    a.save().unwrap();
    (a, inv, x, y)
}

fn add_unknown(v: &mut Vault, inv: Uuid, item: Uuid) {
    newer(
        v,
        inv,
        item,
        |t| {
            t["zones"] = json!({"z1": {"w": 3}});
            t["links"][0]["style"] = json!("pointillé");
        },
        |i| i["fiabilite"] = json!("B2"),
    );
}

#[test]
fn unknown_fields_survive_an_edit() {
    let dir = tempfile::tempdir().unwrap();
    let (mut a, inv, x, y) = setup(dir.path());
    add_unknown(&mut a, inv, x);
    drop(a);
    let mut a = Vault::open(&dir.path().join("a.hush"), Unlock::None, "renard").unwrap();
    a.update_item(inv, x, |i| i.title = "un bis".into()).unwrap();
    a.link(inv, y, x, "retour").unwrap();
    a.save().unwrap();
    let (t, i) = (raw_tree(&mut a, inv), raw_item(&mut a, inv, x));
    let kept = [t["zones"]["z1"]["w"] == json!(3), t["links"][0]["style"] == json!("pointillé"), i["fiabilite"] == json!("B2")];
    assert_eq!(kept, [true; 3], "[tree, link, item]");
}

#[test]
fn unknown_fields_survive_a_merge() {
    let dir = tempfile::tempdir().unwrap();
    let (mut a, inv, x, y) = setup(dir.path());
    let mut b = vault(&dir.path().join("b.hush"), "hibou");
    let send = |from: &mut Vault, to: &mut Vault, name: &str| {
        let p = dir.path().join(name);
        let code = from.share(inv, &p, KdfParams::insecure_fast()).unwrap();
        to.receive(&p, &code).unwrap()[0].outcome
    };
    send(&mut a, &mut b, "1.hush");
    let key = b.identity_for(inv).unwrap().key;
    a.admit_member(inv, &key, "hibou", Role::Writer).unwrap();
    send(&mut a, &mut b, "2.hush");
    // hibou has the newer version; renard changes the same item meanwhile
    add_unknown(&mut b, inv, x);
    a.update_item(inv, x, |i| i.title = "un bis".into()).unwrap();
    a.link(inv, y, x, "retour").unwrap();
    a.save().unwrap();
    assert_eq!(send(&mut b, &mut a, "3.hush"), Outcome::Merged);
    let (t, i) = (raw_tree(&mut a, inv), raw_item(&mut a, inv, x));
    let style = t["links"].as_array().unwrap().iter().any(|l| l["style"] == json!("pointillé"));
    let kept = [t["zones"]["z1"]["w"] == json!(3), style, i["fiabilite"] == json!("B2")];
    assert_eq!(kept, [true; 3], "[tree, link, item]");
    assert_eq!(i["title"], json!("un bis"));
}

/// A signature that ignores what it does not know lets anyone change it unseen.
#[test]
fn the_signature_covers_unknown_fields() {
    let dir = tempfile::tempdir().unwrap();
    let (mut a, inv, x, _) = setup(dir.path());
    add_unknown(&mut a, inv, x);
    let head = a.root.investigations[&inv].head;
    assert_eq!(a.verify(head).unwrap(), Trust::Verified);
    let mut ver: Version = a.get_json(head, kind::VERSION).unwrap();
    let mut t: Value = a.get_json(ver.tree, kind::TREE).unwrap();
    t["zones"]["z1"]["w"] = json!(4);
    ver.tree = a.put_json(Some(inv), kind::TREE, &t).unwrap();
    let forged = a.put_json(Some(inv), kind::VERSION, &ver).unwrap();
    assert_eq!(a.verify(forged).unwrap(), Trust::Invalid);
}

/// Both sides have the newer version and both changed its fields: entry by entry, like the board.
#[test]
fn unknown_fields_changed_on_both_sides_are_merged() {
    let dir = tempfile::tempdir().unwrap();
    let (mut a, inv, x, _) = setup(dir.path());
    a.update_item(inv, x, |i| i.fields = vec![Field::new("Pays", "FR")]).unwrap();
    add_unknown(&mut a, inv, x);
    let mut b = vault(&dir.path().join("b.hush"), "hibou");
    let key = b.identity_for(inv).unwrap().key;
    a.admit_member(inv, &key, "hibou", Role::Writer).unwrap();
    let p = dir.path().join("1.hush");
    let code = a.share(inv, &p, KdfParams::insecure_fast()).unwrap();
    b.receive(&p, &code).unwrap();

    newer(&mut a, inv, x, |t| t["zones"]["a"] = json!(1), |i| i["fiabilite"] = json!("A1"));
    a.update_item(inv, x, |i| i.fields = vec![Field::new("Pays", "BE")]).unwrap();
    a.save().unwrap();
    newer(
        &mut b,
        inv,
        x,
        |t| {
            t["zones"]["b"] = json!(2);
            t["links"][0]["style"] = json!("plein");
        },
        |i| {
            i["fiabilite"] = json!("C3");
            i["fields"][0]["preuve"] = json!("whois");
        },
    );
    let p = dir.path().join("2.hush");
    let code = b.share(inv, &p, KdfParams::insecure_fast()).unwrap();
    let got = a.receive(&p, &code).unwrap();
    assert_eq!((got[0].outcome, got[0].conflicts), (Outcome::Merged, 1));
    let (t, i) = (raw_tree(&mut a, inv), raw_item(&mut a, inv, x));
    assert_eq!(t["zones"], json!({"a": 1, "b": 2, "z1": {"w": 3}}));
    assert_eq!(t["links"][0]["style"], json!("plein"));
    assert_eq!(i["fields"][0], json!({"name": "Pays", "value": "BE", "preuve": "whois"}));
    assert_eq!(i["fiabilite"], json!("A1"), "ours until someone chooses");
    assert_eq!(t["conflicts"][0]["fields"], json!(["fiabilite"]));
    let (_, theirs) = a.conflict_items(inv, x).unwrap();
    assert_eq!(theirs.extra["fiabilite"], json!("C3"));
    let head = a.root.investigations[&inv].head;
    assert_eq!(a.verify(head).unwrap(), Trust::Verified);
}

/// The app sends the details back without what it does not know of them, and moves cards.
#[test]
fn unknown_parts_of_details_and_cards_survive() {
    let dir = tempfile::tempdir().unwrap();
    let (mut a, inv, x, _) = setup(dir.path());
    a.update_item(inv, x, |i| i.fields = vec![Field::new("Pays", "FR")]).unwrap();
    a.move_card(inv, x, 1.0, 2.0).unwrap();
    let card = x.to_string();
    newer(&mut a, inv, x, |t| t["layout"][&card]["z"] = json!(7), |i| i["fields"][0]["preuve"] = json!("whois"));
    a.update_item(inv, x, |i| i.fields = clean_fields(vec![Field::new("Pays", "BE")])).unwrap();
    a.move_card(inv, x, 5.0, 6.0).unwrap();
    a.save().unwrap();
    assert_eq!(raw_item(&mut a, inv, x)["fields"][0], json!({"name": "Pays", "value": "BE", "preuve": "whois"}));
    assert_eq!(raw_tree(&mut a, inv)["layout"][&card], json!({"x": 5.0, "y": 6.0, "z": 7}));
}

/// The vault's own objects: list of investigations, settings, identity.
#[test]
fn unknown_fields_of_the_vault_survive() {
    let dir = tempfile::tempdir().unwrap();
    let (mut a, inv, x, _) = setup(dir.path());
    let mut root = serde_json::to_value(&a.root).unwrap();
    let mut ident: Value = a.get_json(a.root.identity.unwrap(), kind::IDENTITY).unwrap();
    ident["avatar"] = json!("chat");
    root["identity"] = serde_json::to_value(a.put_json(None, kind::IDENTITY, &ident).unwrap()).unwrap();
    root["favoris"] = json!([1]);
    root["settings"]["theme"] = json!("noir");
    root["investigations"][inv.to_string()]["couleur"] = json!("rouge");
    a.root = serde_json::from_value(root).unwrap();
    a.root_dirty = true;
    a.write_root().unwrap();
    drop(a);

    let mut a = Vault::open(&dir.path().join("a.hush"), Unlock::None, "renard").unwrap();
    a.set_identity_name("goupil").unwrap();
    a.set_settings(Settings { auto_lock_minutes: 5, ..Settings::default() });
    a.update_item(inv, x, |i| i.title = "un bis".into()).unwrap();
    a.save().unwrap();
    let root = serde_json::to_value(&a.root).unwrap();
    assert_eq!(root["favoris"], json!([1]));
    assert_eq!((&root["settings"]["theme"], &root["settings"]["auto_lock_minutes"]), (&json!("noir"), &json!(5)));
    assert_eq!(root["investigations"][inv.to_string()]["couleur"], json!("rouge"));
    let ident: Value = a.get_json(a.root.identity.unwrap(), kind::IDENTITY).unwrap();
    assert_eq!((&ident["avatar"], &ident["name"]), (&json!("chat"), &json!("goupil")));
}

/// A decision with more in it than this version knows keeps its id and its signature.
#[test]
fn an_unknown_part_of_a_decision_stays_signed() {
    let raw = json!({
        "investigation": Uuid::nil(), "prev": [], "signer": "ab", "date": "2026-12-23T07:00:00Z",
        "act": {"op": "genesis", "members": [{"key": "ab", "name": "r", "role": "owner", "title": "chef"}], "why": "x"},
        "sig": "s", "place": "Paris"
    });
    let d: Decision = serde_json::from_value(raw.clone()).unwrap();
    assert!(matches!(&d.act, Act::Genesis { members } if members.len() == 1));
    assert_eq!(serde_json::to_value(&d).unwrap(), raw);
    let mut less = raw;
    less["act"].as_object_mut().unwrap().remove("why");
    assert_ne!(gov::decision_id(&serde_json::from_value(less).unwrap()), gov::decision_id(&d));
}

/// An object only an unknown field points to goes with the share, to every kind of vault.
#[test]
fn a_share_takes_what_unknown_fields_point_to() {
    let dir = tempfile::tempdir().unwrap();
    let (mut a, inv, x, _) = setup(dir.path());
    let chunk = a.put(Some(inv), kind::CHUNK, b"apercu").unwrap();
    newer(&mut a, inv, x, |_| {}, |i| i["apercu"] = json!({"objet": chunk.hex()}));
    let p = dir.path().join("1.hush");
    // the share is encrypted, the vault is not: the ids change on the way
    let code = a.share(inv, &p, KdfParams::insecure_fast()).unwrap();
    let mut pkg = Vault::open(&p, Unlock::Credentials(Credentials::password(code)), "x").unwrap();
    let id: Id = raw_item(&mut pkg, inv, x)["apercu"]["objet"].as_str().unwrap().parse().unwrap();
    assert_ne!(id, chunk);
    assert_eq!(pkg.get(id).unwrap().1, b"apercu");
}

/// Numbers with many digits must read back as they were signed.
#[test]
fn drawings_with_long_numbers_stay_verified() {
    let dir = tempfile::tempdir().unwrap();
    let (mut a, inv, _, _) = setup(dir.path());
    let numbers: Vec<f64> = (1..3000).map(|i| (i as f64).sqrt() * 123.456789).collect();
    a.board_put(inv, vec![json!({"id": "e", "points": numbers})]).unwrap();
    a.save().unwrap();
    let head = a.root.investigations[&inv].head;
    assert_eq!(a.verify(head).unwrap(), Trust::Verified);
}
