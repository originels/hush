//! Handing a file or a page to the app the system uses for it.

use std::ffi::OsStr;

use hush_view::Fail;

fn nothing() -> Fail {
    Fail { code: "no_app", message: "aucune app ne peut ouvrir ça sur cet ordinateur".into() }
}

#[cfg(windows)]
pub fn open(what: &OsStr) -> Result<(), Fail> {
    use std::os::windows::ffi::OsStrExt;
    use std::ptr::null;
    use windows_sys::Win32::System::Com::{CoInitializeEx, CoUninitialize, COINIT_APARTMENTTHREADED, COINIT_DISABLE_OLE1DDE};
    use windows_sys::Win32::UI::{Shell::ShellExecuteW, WindowsAndMessaging::SW_SHOWNORMAL};

    let w = |s: &OsStr| s.encode_wide().chain(Some(0)).collect::<Vec<u16>>();
    let (verb, what) = (w(OsStr::new("open")), w(what));
    // SAFETY: both texts end with a zero and outlive the call; COM is let go on the thread that asked for it,
    // and only when it was given.
    let r = unsafe {
        let com = CoInitializeEx(null(), (COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE) as u32);
        let r = ShellExecuteW(std::ptr::null_mut(), verb.as_ptr(), what.as_ptr(), null(), null(), SW_SHOWNORMAL);
        if com >= 0 {
            CoUninitialize();
        }
        r as isize
    };
    if r > 32 { Ok(()) } else { Err(nothing()) }
}

#[cfg(not(windows))]
pub fn open(what: &OsStr) -> Result<(), Fail> {
    let with = if cfg!(target_os = "macos") { "open" } else { "xdg-open" };
    let s = std::process::Command::new(with).arg(what).status().map_err(|_| nothing())?;
    if s.success() { Ok(()) } else { Err(nothing()) }
}
