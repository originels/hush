//! A vault to try the app with, on public things only. Used by the tests and by `examples/serve`.

use std::net::{TcpListener, TcpStream};
use std::path::Path;
use std::sync::Mutex;

use hush_core::{parse_invite, serve_peer_at, sync_with, Ask, Credentials, CreateOptions, Device, Door, Field, KdfParams, LinkOptions, NewItem, Received, Role, Unlock, Vault};
use serde_json::json;
use uuid::Uuid;

pub const PASSWORD: &str = "essai-hush";

/// A 1 × 1 pixel PNG.
pub const PIXEL: &[u8] = &[
    137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0, 31, 21, 196, 137, 0, 0, 0, 13, 73, 68, 65, 84, 120, 218, 99, 100, 248, 207,
    80, 15, 0, 3, 134, 1, 128, 90, 52, 125, 107, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130,
];

const DRAWING: &[u8] = br##"<svg xmlns="http://www.w3.org/2000/svg" width="640" height="400"><rect width="640" height="400" fill="#10233f"/><circle cx="320" cy="200" r="120" fill="#4c9bff"/></svg>"##;

#[allow(dead_code)] // the server shows it all, the tests look inside
pub struct Demo {
    pub project: Uuid,
    pub image: Uuid,
    pub note: Uuid,
}

/// A small file to add, beside the vault.
#[allow(dead_code)]
pub fn file(vault: &str) -> String {
    let p = Path::new(vault).with_file_name("notes.txt");
    std::fs::write(&p, "Un fichier ajouté pour essayer.\n").unwrap();
    p.to_str().unwrap().into()
}

pub const BACKUP: &str = "essai-sauvegarde";

/// Beside a vault made here, its projects in a backup (opened by `BACKUP`) and in a share: their paths,
/// and the code of the share.
#[allow(dead_code)]
pub fn files(vault: &Path, device: Device) -> (String, String, String) {
    let mut v = Vault::open_on(vault, Unlock::Credentials(Credentials::password(PASSWORD)), "", device).unwrap();
    let (b, s) = (vault.with_file_name("Sauvegarde.hush"), vault.with_file_name("Partage.hush"));
    let all: Vec<_> = v.investigations().iter().map(|i| i.uuid).collect();
    v.back_up(&[], &b, BACKUP, KdfParams::insecure_fast()).unwrap();
    let code = v.share_many(&all, &s, KdfParams::insecure_fast()).unwrap();
    (b.to_str().unwrap().into(), s.to_str().unwrap().into(), code)
}

/// Projects of someone this device does not know; `make_on` gives them to an account.
#[allow(dead_code)]
pub fn make(path: &Path, encrypted: bool) -> Demo {
    make_on(path, encrypted, Device::memory())
}

#[allow(dead_code)]
pub fn make_on(path: &Path, encrypted: bool, device: Device) -> Demo {
    let mut v = Vault::create_on(
        path,
        CreateOptions {
            name: "Mes projets".into(),
            credentials: encrypted.then(|| Credentials::password(PASSWORD)),
            kdf: KdfParams::insecure_fast(),
            author: "renard".into(),
        },
        device,
    )
    .unwrap();
    let p = v.create_investigation("originels").unwrap();
    let card = |kind: &str, title: &str, fields: &[(&str, &str)]| NewItem { fields: fields.iter().map(|(n, x)| Field::new(*n, *x)).collect(), ..NewItem::entity(kind, title) };
    let me = v.add_item(p, card("pseudo", "originels", &[("GitHub", "https://github.com/originels"), ("Site web", "originels.github.io")])).unwrap();
    let hush = v.add_item(p, card("autre", "Hush", &[("GitHub", "https://github.com/originels/hush"), ("Licence", "Apache-2.0")])).unwrap();
    let nook = v.add_item(p, card("GitHub", "Nook", &[("Lien du profil", "https://github.com/originels/nook"), ("Adresse IP", "192.0.2.1"), ("Adresse IP #2", "192.0.2.2")])).unwrap();
    let site = v.add_item(p, card("domaine", "originels.github.io", &[])).unwrap();
    let link = v.add_item(p, NewItem { title: "Site de Hush".into(), ..NewItem::link("https://originels.github.io/hush/") }).unwrap();
    let note = v.add_item(p, NewItem::text("À vérifier", "# À vérifier\nLa **date** de la première version <b>publique</b>.")).unwrap();
    let image = v.add_file(p, "logo.svg", "image/svg+xml", DRAWING, None).unwrap();
    let table = v.add_file(p, "versions.csv", "text/csv", &b"version;date\n0.1.0;2026-12-24\n"[..], None).unwrap();
    let folder = v.add_item(p, NewItem::folder("Captures")).unwrap();
    v.add_file(p, "pixel.png", "image/png", PIXEL, Some(folder)).unwrap();
    for (a, b, l) in [(me, hush, "a créé"), (me, nook, "a créé"), (hush, link, ""), (link, site, "hébergé par"), (site, link, "publie")] {
        v.link(p, a, b, l).unwrap();
    }
    for (u, x, y) in [
        (me, 0., 0.), (hush, 380., -150.), (nook, 380., 150.), (link, 760., -150.), (site, 760., 60.),
        (note, -360., 150.), (image, -360., -120.), (table, 60., 330.), (folder, 380., 400.),
    ] {
        v.move_card(p, u, x, y).unwrap();
    }
    v.board_put(
        p,
        vec![
            json!({ "id": "cadre", "type": "area", "x": -500, "y": -230, "w": 290, "h": 500, "text": "À trier", "z": 1 }),
            json!({ "id": "pense-bete", "type": "sticky", "x": 660, "y": 230, "w": 200, "h": 110, "text": "Demander à sol", "z": 2 }),
            json!({ "id": "trait", "type": "ink", "x": -120, "y": -120, "w": 200, "h": 40, "points": [[0, 40], [60, 5], [120, 35], [200, 0]], "color": "red", "z": 3 }),
            json!({ "id": "titre", "type": "label", "x": -60, "y": -170, "w": 90, "h": 22, "text": "Le début", "z": 4 }),
            json!({ "id": format!("faces-{hush}"), "type": "faces", "x": 0, "y": 0, "w": 0, "h": 0, "item": hush.to_string().to_uppercase(), "faces": { "Licence": { "style": "badge", "color": "green", "key": true } }, "z": 5 }),
            json!({ "id": "plus-tard", "type": "quelque-chose-de-nouveau", "x": 0 }),
        ],
    )
    .unwrap();
    v.create_investigation("Un autre projet").unwrap();
    v.save().unwrap();
    Demo { project: p, image, note }
}

/// The same project worked on in another vault, by « hibou », while it changed here too: once taken back,
/// the title and the details of the note, and the text of a card, wait for a choice.
#[allow(dead_code)]
pub fn clash(here: &hush_view::Session, vault: &Path, demo: &Demo) {
    use hush_view::{Device, Session};
    let (p, note) = (demo.project, demo.note);
    let change = |s: &Session, title: &str, text: &str, place: &str| {
        let patch = json!({ "title": title, "text": text, "fields": [{ "name": "Ville", "value": place }] });
        let out = s.change(p, serde_json::from_value(json!([{ "op": "update", "item": note, "patch": patch }])).unwrap()).unwrap();
        assert!(out["failed"].is_null());
    };
    let picks = || serde_json::from_value(json!([{ "investigation": p, "update": null }])).unwrap();
    let (file, other) = (vault.with_file_name("Aller.hush"), vault.with_file_name("Autre.hush"));
    here.back_up(&[p], file.to_str().unwrap(), BACKUP_LONG, KdfParams::insecure_fast()).unwrap();
    let there = Session::new(Device::memory());
    there.create_account("hibou").unwrap();
    there.create(other.to_str().unwrap(), "Autre", Some(BACKUP_LONG.into()), KdfParams::insecure_fast()).unwrap();
    there.receive(file.to_str().unwrap(), BACKUP_LONG, picks()).unwrap();
    change(&there, "Vérifié par hibou", "La date est bonne : **24 décembre 2026**.", "Lyon");
    there.close();
    change(here, "À vérifier encore", "La date reste à trouver.", "Paris");
    let got = here.receive(other.to_str().unwrap(), BACKUP_LONG, serde_json::from_value(json!([{ "investigation": p, "update": p }])).unwrap()).unwrap();
    assert_eq!(got[0]["conflicts"], 1, "{got}");
}

/// Two vaults meet as they would through Tor, over this computer's own network.
#[allow(dead_code)]
pub fn meet(client: &Mutex<Vault>, server: &Mutex<Vault>, ask: Ask, door: Door) -> hush_core::Result<Option<Received>> {
    let l = TcpListener::bind("127.0.0.1:0").unwrap();
    let c = TcpStream::connect(l.local_addr().unwrap()).unwrap();
    let (s, _) = l.accept().unwrap();
    std::thread::scope(|t| {
        t.spawn(move || drop(serve_peer_at(server, s, door)));
        sync_with(client, c, ask)
    })
}

#[allow(dead_code)]
pub fn visitor(path: &Path, name: &str) -> Mutex<Vault> {
    let device = Device::memory();
    device.create_account(name).unwrap();
    let o = CreateOptions { name: name.into(), credentials: None, kdf: KdfParams::insecure_fast(), author: name.into() };
    let mut v = Vault::create_on(path, o, device).unwrap();
    v.set_sync_enabled(true).unwrap();
    Mutex::new(v)
}

/// The token of an invitation, made without Tor.
#[allow(dead_code)]
pub fn invitation(v: &Mutex<Vault>, inv: Uuid, o: LinkOptions) -> Ask {
    let mut v = v.lock().unwrap();
    let id = v.create_link(inv, o).unwrap();
    let code = v.links(inv).into_iter().find(|l| l.id == id).unwrap().code.unwrap();
    Ask::Join(parse_invite(&code).unwrap().1)
}

/// « hibou » writes in the project, « loutre » reads it, « sol » waits to be let in.
#[allow(dead_code)]
pub fn people(vault: &Path, device: Device, inv: Uuid) {
    let mut v = Vault::open_on(vault, Unlock::Credentials(Credentials::password(PASSWORD)), "", device).unwrap();
    v.set_sync_enabled(true).unwrap();
    let v = Mutex::new(v);
    let link = |name: &str, role, waiting_room| LinkOptions { name: name.into(), role, waiting_room, ..Default::default() };
    let door = Door::Investigation(inv);
    for (name, o) in [("hibou", link("Pour hibou", Role::Writer, false)), ("loutre", link("Relecture", Role::Reader, false)), ("sol", link("Sur le salon", Role::Writer, true))] {
        let ask = invitation(&v, inv, o);
        let got = meet(&visitor(&vault.with_file_name(format!("{name}.hush")), name), &v, ask, door);
        assert_eq!(got.is_ok(), name != "sol", "{name}: {:?}", got.err());
    }
    v.lock().unwrap().save().unwrap();
}

#[allow(dead_code)]
const BACKUP_LONG: &str = "cheval lampe rivière citron tambour nuage";
