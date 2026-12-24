// no console window behind the app
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

use hush_view::{Fail, Session};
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

/// The vault double-clicked in the Explorer, given to the app as an argument.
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
fn close(session: State<'_, Session>) {
    session.close()
}

fn main() {
    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .manage(Session::default())
        .invoke_handler(tauri::generate_handler![pick, given, info, open, project, picture, close])
        .run(tauri::generate_context!())
        .expect("Hush could not start");
}
