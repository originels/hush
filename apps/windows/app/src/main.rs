// The Windows app, and the Linux one: only their packages differ (tauri.linux.conf.json).

// no console window behind the app
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use hush_view::{Device, Fail, KdfParams, Pick, Session, Step};
use serde_json::Value;
use tauri::{ipc::Response, AppHandle, State};
use tauri_plugin_dialog::DialogExt;
use uuid::Uuid;

// `async`: away from the window's thread, which would freeze while a key is derived.

#[tauri::command(async)]
fn pick(app: AppHandle, keyfile: bool) -> Option<String> {
    let mut d = app.dialog().file();
    if !keyfile {
        d = d.add_filter("Hush", &["hush"]);
    }
    d.blocking_pick_file()?.into_path().ok()?.into_os_string().into_string().ok()
}

/// The files to put in a project.
#[tauri::command(async)]
fn pick_files(app: AppHandle) -> Vec<String> {
    let l = app.dialog().file().blocking_pick_files().unwrap_or_default();
    l.into_iter().filter_map(|f| f.into_path().ok()?.into_os_string().into_string().ok()).collect()
}

/// Where a new vault goes.
#[tauri::command(async)]
fn place(app: AppHandle, name: String) -> Option<String> {
    let f = app.dialog().file().add_filter("Hush", &["hush"]).set_file_name(format!("{name}.hush"));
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
fn open(session: State<'_, Session>, path: String, password: Option<String>, keyfile: Option<String>) -> Result<Value, Fail> {
    session.open(&path, password, keyfile)
}

#[tauri::command(async)]
fn project(session: State<'_, Session>, inv: Uuid) -> Result<Value, Fail> {
    session.project(inv)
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
fn create(session: State<'_, Session>, path: String, name: String, password: String) -> Result<Value, Fail> {
    session.create(&path, &name, password, KdfParams::default())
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
fn unsaved(session: State<'_, Session>) -> bool {
    session.unsaved()
}

#[tauri::command(async)]
fn close(session: State<'_, Session>) {
    session.close()
}

fn main() {
    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .manage(Session::new(Device::standard().expect("no folder for this user")))
        .invoke_handler(tauri::generate_handler![
            pick, pick_files, place, given, info, open, project, picture, account, create_account, create, projects, create_project, look_into, receive, change, unsaved, close
        ])
        .run(tauri::generate_context!())
        .expect("Hush could not start");
}
