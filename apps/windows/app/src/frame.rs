//! The window, in the shape of the Mac's: no title bar over the page, and round corners.
//!
//! Windows 11 rounds the corners, draws the shadow and squares the window when it is snapped, all by itself. Elsewhere
//! the window is see-through and the page (ui/frame.js) rounds its own corners, when the system can show that: on Linux
//! it depends on the desktop. The page also draws the three buttons, those of the system and where the system has them.

use std::sync::{Mutex, OnceLock};

use serde_json::{json, Value};
use tauri::{App, WebviewWindow, WebviewWindowBuilder, WindowEvent};

/// What the page was last told.
static TOLD: Mutex<Value> = Mutex::new(Value::Null);
static WINDOW: OnceLock<WebviewWindow> = OnceLock::new();

/// How the page draws the frame. To be asked for on the thread of the window.
#[tauri::command]
pub fn frame(window: WebviewWindow) -> Value {
    let (style, clear, square, start, end) = system::frame(&window);
    let now = json!({ "style": style, "round": clear && !square, "maximized": window.is_maximized().unwrap_or(false), "start": start, "end": end });
    *TOLD.lock().unwrap() = now.clone();
    now
}

/// Where the page drew the maximize button, in pixels of the screen, for the snap layouts of Windows 11.
#[tauri::command]
pub fn maximize_at(window: WebviewWindow, x: i32, y: i32, w: i32, h: i32) {
    system::maximize_at(&window, x, y, w, h);
}

/// Tells the page, when something changed.
fn tell(window: &WebviewWindow) {
    let before = TOLD.lock().unwrap().clone();
    let now = frame(window.clone());
    if now != before {
        let _ = window.eval(format!("framed({now})"));
    }
}

pub fn open(app: &App) -> tauri::Result<()> {
    let b = WebviewWindowBuilder::from_config(app.handle(), &app.config().app.windows[0])?;
    let window = system::build(b)?;
    let _ = WINDOW.set(window.clone());
    system::watch(&window);
    let w = window.clone();
    window.on_window_event(move |e| {
        if let WindowEvent::Resized(_) = e {
            tell(&w);
        }
    });
    Ok(())
}

type Builder<'a> = WebviewWindowBuilder<'a, tauri::Wry, tauri::AppHandle>;
type Shape = (&'static str, bool, bool, Vec<String>, Vec<String>);

#[cfg(windows)]
mod system {
    use std::cell::Cell;

    use tauri::{window::Color, WebviewWindow};
    use windows_sys::w;
    use windows_sys::Wdk::System::SystemServices::RtlGetVersion;
    use windows_sys::Win32::Foundation::{HWND, LPARAM, LRESULT, WPARAM};
    use windows_sys::Win32::Graphics::Dwm::DwmSetWindowAttribute;
    use windows_sys::Win32::Graphics::Gdi::{GetStockObject, NULL_BRUSH};
    use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
    use windows_sys::Win32::System::SystemInformation::OSVERSIONINFOW;
    use windows_sys::Win32::UI::Input::KeyboardAndMouse::{TrackMouseEvent, TME_LEAVE, TME_NONCLIENT, TRACKMOUSEEVENT};
    use windows_sys::Win32::UI::WindowsAndMessaging::*;

    use super::{Builder, Shape};

    fn eleven() -> bool {
        // SAFETY: a plain structure of numbers, whose size is given as asked
        unsafe {
            let mut v: OSVERSIONINFOW = std::mem::zeroed();
            v.dwOSVersionInfoSize = size_of::<OSVERSIONINFOW>() as u32;
            RtlGetVersion(&mut v) == 0 && v.dwBuildNumber >= 22000
        }
    }

    pub fn build(b: Builder) -> tauri::Result<WebviewWindow> {
        let b = b.decorations(false).shadow(eleven());
        if eleven() { b.build() } else { b.transparent(true).background_color(Color(0, 0, 0, 0)).build() }
    }

    pub fn frame(_: &WebviewWindow) -> Shape {
        let maximized = WINDOW_HANDLE.get().is_some_and(|h| unsafe { IsZoomed(*h as HWND) } != 0);
        ("windows", !eleven(), maximized, vec![], ["minimize", "maximize", "close"].map(String::from).to_vec())
    }

    static WINDOW_HANDLE: std::sync::OnceLock<isize> = std::sync::OnceLock::new();

    pub fn watch(w: &WebviewWindow) {
        let Ok(h) = w.hwnd() else { return };
        let _ = WINDOW_HANDLE.set(h.0 as isize);
        if eleven() {
            // DWMWA_WINDOW_CORNER_PREFERENCE: DWMWCP_ROUND, then DWMWA_BORDER_COLOR: the light edge of the panels
            for (what, value) in [(33, 2u32), (34, 0x0042_4242)] {
                // SAFETY: a live window of this app; both attributes are four bytes
                unsafe { DwmSetWindowAttribute(h.0 as HWND, what, (&raw const value).cast(), 4) };
            }
        }
    }

    thread_local! { static OVER: Cell<(HWND, bool)> = const { Cell::new((std::ptr::null_mut(), false)) }; }

    /// Windows shows its snap layouts over a maximize button only if a window says it is one, and the page cannot. So a
    /// small window that draws nothing lies on the page's button: it says so, and passes on the pointer and the click.
    pub fn maximize_at(w: &WebviewWindow, x: i32, y: i32, wide: i32, high: i32) {
        let Ok(parent) = w.hwnd() else { return };
        if !eleven() {
            return;
        }
        // SAFETY: on the thread of the window (a command that is not async); the class lives as long as the app
        unsafe {
            let (mut over, on) = OVER.get();
            if over.is_null() {
                let mut class: WNDCLASSW = std::mem::zeroed();
                class.lpfnWndProc = Some(said);
                class.hInstance = GetModuleHandleW(std::ptr::null());
                class.hbrBackground = GetStockObject(NULL_BRUSH);
                class.hCursor = LoadCursorW(std::ptr::null_mut(), IDC_ARROW);
                class.lpszClassName = w!("HushMaximize");
                RegisterClassW(&class);
                over = CreateWindowExW(0, class.lpszClassName, w!(""), WS_CHILD | WS_VISIBLE | WS_CLIPSIBLINGS, x, y, wide, high, parent.0 as HWND, std::ptr::null_mut(), class.hInstance, std::ptr::null());
                OVER.set((over, on));
            }
            if !over.is_null() {
                SetWindowPos(over, HWND_TOP, x, y, wide, high, SWP_NOACTIVATE | SWP_NOOWNERZORDER);
            }
        }
    }

    fn hover(on: bool) {
        let (over, was) = OVER.get();
        if on != was {
            OVER.set((over, on));
            if let Some(w) = super::WINDOW.get() {
                let _ = w.eval(format!("overMaximize({on})"));
            }
        }
    }

    unsafe extern "system" fn said(h: HWND, message: u32, wp: WPARAM, lp: LPARAM) -> LRESULT {
        match message {
            WM_NCHITTEST => return HTMAXBUTTON as LRESULT,
            WM_NCMOUSEMOVE => {
                hover(true);
                let mut t = TRACKMOUSEEVENT { cbSize: size_of::<TRACKMOUSEEVENT>() as u32, dwFlags: TME_LEAVE | TME_NONCLIENT, hwndTrack: h, dwHoverTime: 0 };
                TrackMouseEvent(&mut t);
            }
            WM_NCMOUSELEAVE => hover(false),
            // the system would wait here for the button to come up, and keep it
            WM_NCLBUTTONDOWN | WM_NCLBUTTONDBLCLK => return 0,
            WM_NCLBUTTONUP => {
                hover(false);
                let parent = GetParent(h);
                PostMessageW(parent, WM_SYSCOMMAND, if IsZoomed(parent) != 0 { SC_RESTORE } else { SC_MAXIMIZE } as WPARAM, 0);
                return 0;
            }
            _ => {}
        }
        DefWindowProcW(h, message, wp, lp)
    }
}

#[cfg(target_os = "linux")]
mod system {
    use gtk::{gdk::WindowState, prelude::*};
    use tauri::{window::Color, WebviewWindow};

    use super::{Builder, Shape};

    pub fn build(b: Builder) -> tauri::Result<WebviewWindow> {
        b.decorations(false).transparent(true).background_color(Color(0, 0, 0, 0)).build()
    }

    /// The names of the buttons before and after the title, as this desktop has them.
    fn buttons() -> (Vec<String>, Vec<String>) {
        let said = gtk::Settings::default().and_then(|s| s.property::<Option<String>>("gtk-decoration-layout")).unwrap_or_default();
        let known = |s: &str| s.split(',').map(str::trim).filter(|b| ["minimize", "maximize", "close"].contains(b)).map(String::from).collect::<Vec<_>>();
        let (start, end) = said.split_once(':').unwrap_or(("", &said));
        let (start, mut end) = (known(start), known(end));
        // some desktops name none: a window without a title bar still has to be closed
        if !start.iter().chain(&end).any(|b| b == "close") {
            end = ["minimize", "maximize", "close"].map(String::from).into_iter().filter(|b| !start.contains(b)).collect();
        }
        (start, end)
    }

    pub fn frame(w: &WebviewWindow) -> Shape {
        let (start, end) = buttons();
        let Ok(g) = w.gtk_window() else { return ("linux", false, false, start, end) };
        let clear = GtkWindowExt::screen(&g).is_some_and(|s| s.is_composited() && s.rgba_visual().is_some());
        let sides = WindowState::MAXIMIZED | WindowState::FULLSCREEN | WindowState::TILED | WindowState::TOP_TILED | WindowState::BOTTOM_TILED | WindowState::LEFT_TILED | WindowState::RIGHT_TILED;
        let square = g.window().is_some_and(|x| x.state().intersects(sides));
        ("linux", clear, square, start, end)
    }

    /// The compositor of a desktop can be turned off and on; a window can be put against a side.
    pub fn watch(w: &WebviewWindow) {
        let Ok(g) = w.gtk_window() else { return };
        if let Some(s) = GtkWindowExt::screen(&g) {
            let w = w.clone();
            s.connect_composited_changed(move |_| super::tell(&w));
        }
        let w = w.clone();
        g.connect_window_state_event(move |_, _| {
            super::tell(&w);
            gtk::glib::Propagation::Proceed
        });
    }

    pub fn maximize_at(_: &WebviewWindow, _: i32, _: i32, _: i32, _: i32) {}
}

// not published: only so that this compiles on the Mac it is written on
#[cfg(target_os = "macos")]
mod system {
    use tauri::WebviewWindow;

    use super::{Builder, Shape};

    pub fn build(b: Builder) -> tauri::Result<WebviewWindow> {
        b.build()
    }
    pub fn frame(_: &WebviewWindow) -> Shape {
        ("none", false, false, vec![], vec![])
    }
    pub fn watch(_: &WebviewWindow) {}
    pub fn maximize_at(_: &WebviewWindow, _: i32, _: i32, _: i32, _: i32) {}
}
