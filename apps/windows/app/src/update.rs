//! A newer Hush, from its GitHub releases: hush-update finds it, downloads it and checks that Hush signed it.
//! On Windows its installer runs without a window once Hush has quit. On Linux the package belongs to the system,
//! which asks for the person's password: it is installed while Hush is open, and used at its next start.

use std::path::PathBuf;
use std::sync::Mutex;

use hush_view::update::{self, Found};
use hush_view::Fail;
use tauri::{AppHandle, Manager, State};

#[derive(Default)]
pub struct Update {
    /// The checked file, and what was signed of it.
    file: Mutex<Option<(PathBuf, Found)>>,
    again: Mutex<bool>,
    /// Held by each open Hush: the installer of Windows closes them all.
    #[cfg(windows)]
    here: Mutex<Option<std::fs::File>>,
}

fn dir(app: &AppHandle) -> Option<PathBuf> {
    Some(app.path().app_cache_dir().ok()?.join("update"))
}

fn fault(f: update::Fault) -> Fail {
    Fail { code: f.code(), message: "mise à jour impossible".into() }
}

/// What to download for this computer. None: this copy was not installed from one of our files.
#[cfg(windows)]
fn name() -> Option<&'static str> {
    // the installer writes it beside the app
    std::env::current_exe().ok()?.with_file_name("uninstall.exe").exists().then_some("Hush-Windows.exe")
}

#[cfg(not(windows))]
fn name() -> Option<&'static str> {
    let me = std::env::current_exe().ok()?;
    let owns = |tool: &str, ask: &str| {
        let r = std::process::Command::new(tool).arg(ask).arg(&me).stdout(std::process::Stdio::null()).stderr(std::process::Stdio::null()).status();
        r.is_ok_and(|s| s.success())
    };
    let arm = match std::env::consts::ARCH {
        "x86_64" => false,
        "aarch64" => true,
        _ => return None,
    };
    if owns("dpkg", "-S") {
        Some(if arm { "Hush-Linux-arm64.deb" } else { "Hush-Linux-x64.deb" })
    } else if owns("rpm", "-qf") {
        Some(if arm { "Hush-Linux-arm64.rpm" } else { "Hush-Linux-x64.rpm" })
    } else {
        None
    }
}

/// How this computer installs one: « quit », « password », or null when it cannot look for any.
#[tauri::command(async)]
pub fn update_way() -> Option<&'static str> {
    (update::ready() && name().is_some()).then_some(if cfg!(windows) { "quit" } else { "password" })
}

#[tauri::command(async)]
pub fn update_look(app: AppHandle) -> Result<Option<Found>, Fail> {
    let Some(file) = name() else { return Ok(None) };
    let r = update::look(env!("CARGO_PKG_VERSION"), file).map_err(fault)?;
    // the one that was just installed
    if let (None, Some(d)) = (&r, dir(&app)) {
        let _ = std::fs::remove_dir_all(d);
    }
    Ok(r)
}

/// Downloads it; the page is told how much arrived.
#[tauri::command(async)]
pub fn update_fetch(app: AppHandle, state: State<'_, Update>, found: Found) -> Result<(), Fail> {
    let (d, w) = (dir(&app).ok_or_else(|| fault(update::Fault::Disk))?, app.get_webview_window("main"));
    let mut told = std::time::Instant::now();
    let p = update::fetch(&found, &d, |n| {
        if told.elapsed().as_millis() > 200 {
            told = std::time::Instant::now();
            if let Some(w) = &w {
                let _ = w.eval(format!("arrived({n})"));
            }
        }
    })
    .map_err(fault)?;
    *state.file.lock().unwrap() = Some((p, found));
    Ok(())
}

/// Linux: has the system install it. False: the person did not give their password.
#[cfg(not(windows))]
#[tauri::command(async)]
pub fn update_install(state: State<'_, Update>) -> Result<bool, Fail> {
    let cannot = || Fail { code: "by_hand", message: "mise à jour impossible".into() };
    let (p, f) = state.file.lock().unwrap().clone().ok_or_else(cannot)?;
    if !update::intact(&p, &f.entry) {
        return Err(fault(update::Fault::NotOurs));
    }
    let has = |t: &str| ["/usr/bin", "/bin", "/usr/sbin", "/sbin"].iter().map(|d| PathBuf::from(d).join(t)).find(|p| p.exists());
    // the tools that also bring what the new version may need
    let ways: &[(&str, &[&str])] = if p.extension().is_some_and(|e| e == "deb") {
        &[("apt-get", &["install", "-y"]), ("dpkg", &["-i"])]
    } else {
        &[("dnf", &["install", "-y", "--nogpgcheck"]), ("zypper", &["--non-interactive", "install", "--allow-unsigned-rpm"]), ("rpm", &["-U"])]
    };
    let (tool, args) = ways.iter().find_map(|(t, a)| Some((has(t)?, *a))).ok_or_else(cannot)?;
    let s = std::process::Command::new("pkexec").arg(tool).args(args).arg(&p).status().map_err(|_| cannot())?;
    match s.code() {
        Some(0) => Ok(true),
        // the window that asks for the password was closed
        Some(126) => Ok(false),
        _ => Err(cannot()),
    }
}

#[cfg(windows)]
#[tauri::command(async)]
pub fn update_install() -> Result<bool, Fail> {
    Ok(true)
}

/// Quits, and starts the new one. The page has saved what was being written.
#[tauri::command(async)]
pub fn update_restart(app: AppHandle, state: State<'_, Update>) {
    *state.again.lock().unwrap() = true;
    app.exit(0);
}

/// Says that this Hush is open.
#[cfg(windows)]
pub fn start(app: &AppHandle) {
    let Some(d) = app.path().app_cache_dir().ok() else { return };
    let _ = std::fs::create_dir_all(&d);
    if let Ok(f) = std::fs::File::create(d.join("open")) {
        let _ = f.try_lock_shared();
        *app.state::<Update>().here.lock().unwrap() = Some(f);
    }
}

/// The last thing Hush does, once the vault is closed.
#[cfg(windows)]
pub fn finish(app: &AppHandle) {
    use std::os::windows::process::CommandExt;
    let s = app.state::<Update>();
    let Some((p, f)) = s.file.lock().unwrap().take() else { return };
    // another Hush is open: it would be closed under its person's hands. The next one that quits installs it.
    let Some(here) = s.here.lock().unwrap().take() else { return };
    let _ = here.unlock();
    // one that is closing too takes a moment
    let alone = (0..30).any(|_| here.try_lock().is_ok() || { std::thread::sleep(std::time::Duration::from_millis(100)); false });
    if !alone || !update::intact(&p, &f.entry) {
        return;
    }
    // no window at all, the language and the folder of the first time; /R: starts Hush after
    let args = if *s.again.lock().unwrap() { "/S /UPDATE /R" } else { "/S /UPDATE" };
    let _ = std::process::Command::new(p).raw_arg(args).spawn();
}

#[cfg(not(windows))]
pub fn finish(app: &AppHandle) {
    if *app.state::<Update>().again.lock().unwrap() {
        // not this file, which the package replaced: the one that has its name now
        if let Ok(me) = std::env::current_exe() {
            let me = me.to_string_lossy().trim_end_matches(" (deleted)").to_owned();
            let _ = std::process::Command::new(me).spawn();
        }
    }
}
