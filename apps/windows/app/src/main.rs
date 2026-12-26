// The Windows app, and the Linux one: only their packages differ (tauri.linux.conf.json).

// no console window behind the app
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod frame;
mod system;
mod update;

use hush_view::{copies, web_address, Decision, Device, Fail, Field, KdfParams, LinkOptions, Looked, Manual, Pick, Reading, Session, Step, Tor};
use serde_json::{json, Value};
use tauri::{ipc::Response, AppHandle, DragDropEvent, Manager, RunEvent, State, WebviewEvent};
use tauri_plugin_dialog::{DialogExt, FileDialogBuilder};
use uuid::Uuid;

/// A dialog of the system to choose files. On Windows it is tied to the window: else it has its own place in the
/// taskbar, and can be lost behind.
fn dialog(app: &AppHandle) -> FileDialogBuilder<tauri::Wry> {
    let d = app.dialog().file();
    #[cfg(windows)]
    if let Some(w) = app.get_webview_window("main") {
        return d.set_parent(&w);
    }
    d
}

// `async`: away from the window's thread, which would freeze while a key is derived.

#[tauri::command(async)]
fn pick(app: AppHandle, keyfile: bool) -> Option<String> {
    let mut d = dialog(&app);
    if !keyfile {
        d = d.add_filter("Hush", &["hush"]);
    }
    d.blocking_pick_file()?.into_path().ok()?.into_os_string().into_string().ok()
}

/// The files to put in a project.
#[tauri::command(async)]
fn pick_files(app: AppHandle, images: bool) -> Vec<String> {
    let mut d = dialog(&app);
    if images {
        d = d.add_filter("Images", &["png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "avif", "heic", "tif", "tiff"]);
    }
    let l = d.blocking_pick_files().unwrap_or_default();
    l.into_iter().filter_map(|f| f.into_path().ok()?.into_os_string().into_string().ok()).collect()
}

/// Where a new vault goes.
#[tauri::command(async)]
fn place(app: AppHandle, name: String) -> Option<String> {
    let f = dialog(&app).add_filter("Hush", &["hush"]).set_file_name(format!("{name}.hush"));
    let p = f.blocking_save_file()?.into_path().ok()?.into_os_string().into_string().ok()?;
    // Linux gives the name as typed: without its ending, a double-click would not open it
    Some(if p.to_lowercase().ends_with(".hush") { p } else { p + ".hush" })
}

/// The vault double-clicked in the files of the system, given to the app as an argument.
#[tauri::command]
fn given() -> Option<String> {
    std::env::args_os().nth(1)?.into_string().ok().filter(|a| a.to_lowercase().ends_with(".hush"))
}

#[tauri::command(async)]
fn info(path: String) -> Result<Value, Fail> {
    Session::info(&path)
}

#[tauri::command(async)]
fn open(session: State<'_, Session>, path: String, password: Option<String>, keyfile: Option<String>, pieces: Option<Vec<String>>) -> Result<Value, Fail> {
    session.open(&path, password, keyfile, pieces)
}

#[tauri::command(async)]
fn project(session: State<'_, Session>, inv: Uuid) -> Result<Value, Fail> {
    session.project(inv)
}

#[tauri::command(async)]
fn same(session: State<'_, Session>, inv: Uuid, values: Vec<Looked>, except: Option<Uuid>) -> Result<Value, Fail> {
    session.same(inv, &values, except)
}

#[tauri::command(async)]
fn timeline(session: State<'_, Session>, inv: Uuid, how: Reading) -> Result<Value, Fail> {
    session.timeline(inv, how)
}

#[tauri::command(async)]
fn read_dates(dates: Vec<Field>, how: Reading) -> Value {
    Session::read_dates(&dates, how)
}

#[tauri::command(async)]
fn places(session: State<'_, Session>, inv: Uuid, lang: String) -> Result<Value, Fail> {
    session.places(inv, &lang)
}

/// What is drawn under the places, and the names of the cities in sight.
#[tauri::command(async)]
fn atlas(lang: String) -> Value {
    json!(hush_view::atlas(&lang))
}

/// What the details of cards name: places, addresses, trips.
#[tauri::command(async)]
fn sights(lang: String, cards: Vec<hush_view::Card>) -> Value {
    json!(hush_view::sights(&cards, &lang))
}

/// The shape of a region, of a country…
#[tauri::command(async)]
fn area(ask: hush_view::Wanted) -> Value {
    json!(hush_view::area(&ask))
}

/// What this device knows of IP addresses.
#[tauri::command(async)]
fn ips(session: State<'_, Session>, ips: Vec<String>) -> Value {
    session.ips(&ips)
}

/// What the public registers say of one, through Tor. Waits on the network.
#[tauri::command(async)]
fn register(session: State<'_, Session>, ip: String) -> Result<Value, Fail> {
    session.register(&ip)
}

/// The streets under them. Waits on the network.
#[tauri::command(async)]
fn streets(ask: Value) -> Result<Value, Fail> {
    hush_view::streets::answer(&ask, hush_view::fold).map_err(|f| Fail { code: f.code(), message: "rues indisponibles".into() })
}

#[tauri::command(async)]
fn cities_in(lang: String, lat: (f64, f64), lon: (f64, f64), most: usize) -> Value {
    json!(hush_view::cities_in(&lang, lat, lon, most))
}

#[tauri::command(async)]
fn history(session: State<'_, Session>, inv: Uuid) -> Result<Value, Fail> {
    session.history(inv)
}

#[tauri::command(async)]
fn diff(session: State<'_, Session>, inv: Uuid, from: String) -> Result<Value, Fail> {
    session.diff(inv, &from)
}

#[tauri::command(async)]
fn item_history(session: State<'_, Session>, inv: Uuid, item: Uuid) -> Result<Value, Fail> {
    session.item_history(inv, item)
}

#[tauri::command(async)]
fn value_history(session: State<'_, Session>, inv: Uuid, item: Uuid, name: Option<String>) -> Result<Value, Fail> {
    session.value_history(inv, item, name)
}

#[tauri::command(async)]
fn picture(session: State<'_, Session>, inv: Uuid, item: Uuid) -> Result<Response, Fail> {
    session.picture(inv, item).map(Response::new)
}

#[tauri::command(async)]
fn account(session: State<'_, Session>) -> Result<Value, Fail> {
    session.account()
}

#[tauri::command(async)]
fn create_account(session: State<'_, Session>, name: String) -> Result<Value, Fail> {
    session.create_account(&name)
}

#[tauri::command(async)]
fn set_name(session: State<'_, Session>, name: String) -> Result<Value, Fail> {
    session.set_name(&name)
}

#[tauri::command(async)]
fn set_name_here(session: State<'_, Session>, inv: Uuid, name: String) -> Result<Value, Fail> {
    session.set_name_here(inv, &name)
}

#[tauri::command(async)]
fn photo(session: State<'_, Session>) -> Result<Response, Fail> {
    session.photo().map(Response::new)
}

#[tauri::command(async)]
fn set_photo(session: State<'_, Session>, photo: Vec<u8>) -> Result<Value, Fail> {
    session.set_photo(&photo)
}

#[tauri::command(async)]
fn share_photo(session: State<'_, Session>, on: bool) -> Result<Value, Fail> {
    session.share_photo(on)
}

#[tauri::command(async)]
fn rename_vault(session: State<'_, Session>, name: String) -> Result<Value, Fail> {
    session.rename_vault(&name)
}

#[tauri::command(async)]
fn change_password(session: State<'_, Session>, password: String) -> Result<Value, Fail> {
    session.change_password(password, KdfParams::default())
}

/// Shows the folder a vault is in.
#[tauri::command(async)]
fn show_folder(path: String) -> Result<(), Fail> {
    match std::path::Path::new(&path).parent().filter(|d| d.is_absolute() && d.is_dir()) {
        Some(d) => system::open(d.as_os_str()),
        None => Err(Fail { code: "not_found", message: "dossier introuvable".into() }),
    }
}

#[tauri::command(async)]
fn create(session: State<'_, Session>, path: String, name: String, password: Option<String>, paranoid: bool) -> Result<Value, Fail> {
    session.create(&path, &name, password, if paranoid { KdfParams::paranoid() } else { KdfParams::default() })
}

#[tauri::command(async)]
fn projects(session: State<'_, Session>) -> Result<Value, Fail> {
    session.projects()
}

#[tauri::command(async)]
fn create_project(session: State<'_, Session>, title: String) -> Result<Uuid, Fail> {
    session.create_project(&title)
}

#[tauri::command(async)]
fn rename_project(session: State<'_, Session>, inv: Uuid, title: String) -> Result<Value, Fail> {
    session.rename_project(inv, &title)
}

#[tauri::command(async)]
fn delete_project(session: State<'_, Session>, inv: Uuid) -> Result<Value, Fail> {
    session.delete_project(inv)
}

#[tauri::command(async)]
fn back_up(session: State<'_, Session>, invs: Vec<Uuid>, path: String, password: String) -> Result<(), Fail> {
    session.back_up(&invs, &path, &password, KdfParams::default())
}

#[tauri::command(async)]
fn share(session: State<'_, Session>, invs: Vec<Uuid>, path: String) -> Result<String, Fail> {
    session.share(&invs, &path, KdfParams::default())
}

#[tauri::command]
fn strength(password: String) -> Value {
    serde_json::json!(Session::strength(&password))
}

#[tauri::command(async)]
fn content(session: State<'_, Session>, inv: Uuid, item: Uuid) -> Result<Response, Fail> {
    session.content(inv, item).map(Response::new)
}

/// Opens a copy of a file with its own app.
#[tauri::command(async)]
fn open_file(session: State<'_, Session>, inv: Uuid, item: Uuid) -> Result<(), Fail> {
    system::open(session.copy(inv, item)?.as_os_str())
}

#[tauri::command(async)]
fn open_link(url: String) -> Result<(), Fail> {
    system::open(web_address(&url)?.as_ref())
}

/// Asks where, then writes a file out of the vault. False: nowhere.
#[tauri::command(async)]
fn export(app: AppHandle, session: State<'_, Session>, inv: Uuid, item: Uuid) -> Result<bool, Fail> {
    let name = session.file_name(inv, item)?;
    let mut d = dialog(&app).set_file_name(&name);
    // Windows hides the ending of the name: without this one, a file given another name would lose it
    if let Some(ending) = std::path::Path::new(&name).extension().and_then(|e| e.to_str()) {
        d = d.add_filter(ending.to_uppercase(), &[ending]);
    }
    let to = d.blocking_save_file();
    let Some(to) = to.and_then(|f| f.into_path().ok()?.into_os_string().into_string().ok()) else { return Ok(false) };
    session.export(inv, item, &to).map(|()| true)
}

#[tauri::command(async)]
fn look_into(session: State<'_, Session>, path: String, secret: String) -> Result<Value, Fail> {
    session.look_into(&path, &secret)
}

#[tauri::command(async)]
fn receive(session: State<'_, Session>, path: String, secret: String, picks: Vec<Pick>) -> Result<Value, Fail> {
    session.receive(&path, &secret, picks)
}

#[tauri::command(async)]
fn change(session: State<'_, Session>, inv: Uuid, steps: Vec<Step>) -> Result<Value, Fail> {
    session.change(inv, steps)
}

#[tauri::command(async)]
fn members(session: State<'_, Session>, inv: Uuid) -> Result<Value, Fail> {
    session.members(inv)
}

#[tauri::command(async)]
fn decide(session: State<'_, Session>, inv: Uuid, what: Decision) -> Result<Value, Fail> {
    session.decide(inv, what)
}

#[tauri::command(async)]
fn member_photo(session: State<'_, Session>, inv: Uuid, key: String) -> Result<Response, Fail> {
    session.member_photo(inv, &key).map(Response::new)
}

#[tauri::command(async)]
fn create_link(session: State<'_, Session>, inv: Uuid, options: LinkOptions) -> Result<Value, Fail> {
    session.create_link(inv, options)
}

#[tauri::command(async)]
fn manual(session: State<'_, Session>, inv: Uuid, what: Manual) -> Result<Value, Fail> {
    session.manual(inv, what)
}

#[tauri::command(async)]
fn sync_info(session: State<'_, Session>, inv: Option<Uuid>) -> Result<Value, Fail> {
    session.sync_info(inv)
}

#[tauri::command(async)]
fn tor(session: State<'_, Session>, way: Tor) -> Result<(), Fail> {
    session.tor(way)
}

/// For what waits on other members through Tor, up to a minute: on a thread made for that. Tor runs its
/// own tasks, which cannot be waited for from the app's.
async fn waiting(app: AppHandle, f: impl FnOnce(&Session) -> Result<Value, Fail> + Send + 'static) -> Result<Value, Fail> {
    let r = tauri::async_runtime::spawn_blocking(move || f(&app.state::<Session>())).await;
    r.unwrap_or_else(|_| Err(Fail { code: "network", message: "hors ligne pour l'instant".into() }))
}

#[tauri::command]
async fn explore(app: AppHandle, ask: Value) -> Result<Value, Fail> {
    waiting(app, move |s| s.explore(&ask)).await
}

#[tauri::command]
async fn sync(app: AppHandle, inv: Uuid) -> Result<Value, Fail> {
    waiting(app, move |s| s.sync(inv)).await
}

#[tauri::command]
async fn join(app: AppHandle, code: String, password: Option<String>) -> Result<Value, Fail> {
    waiting(app, move |s| s.join(&code, password)).await
}

#[tauri::command(async)]
fn unsaved(session: State<'_, Session>) -> bool {
    session.unsaved()
}

#[tauri::command(async)]
fn close(session: State<'_, Session>) {
    session.close()
}

fn main() {
    copies::sweep();
    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .manage(Session::new(Device::standard().expect("no folder for this user")))
        .manage(update::Update::default())
        .invoke_handler(tauri::generate_handler![
            pick, pick_files, place, given, info, open, project, same, timeline, read_dates, places, atlas, sights, area, ips, register, explore, cities_in, streets, history, diff, item_history, value_history, picture, account, create_account, set_name, set_name_here, photo, set_photo, share_photo, rename_vault, change_password, show_folder, create, projects, create_project,
            rename_project, delete_project, back_up, share, strength, content, open_file, open_link, export, look_into, receive, change, members, decide, member_photo, create_link, manual, sync_info, tor,
            sync, join, unsaved, close, update::update_way, update::update_look, update::update_fetch, update::update_install, update::update_restart, frame::frame, frame::maximize_at
        ])
        .setup(|app| {
            if let Ok(d) = app.path().resource_dir() {
                hush_view::ip_file(d.join("hush.ip"));
            }
            #[cfg(windows)]
            update::start(app.handle());
            Ok(frame::open(app)?)
        })
        // files dropped on the window: the page says where they go
        .on_webview_event(|w, e| {
            if let WebviewEvent::DragDrop(d) = e {
                let (what, paths) = match d {
                    DragDropEvent::Enter { .. } => ("over", vec![]),
                    DragDropEvent::Drop { paths, .. } => ("drop", paths.iter().filter_map(|p| p.to_str()).collect()),
                    DragDropEvent::Leave => ("leave", vec![]),
                    _ => return,
                };
                let _ = w.eval(format!("dropped({}, {})", serde_json::json!(what), serde_json::json!(paths)));
            }
        })
        .build(tauri::generate_context!())
        .expect("Hush could not start")
        .run(|app, e| {
            // the copies being looked at go with the app
            if let RunEvent::Exit = e {
                app.state::<Session>().close();
                update::finish(app);
            }
        });
}
