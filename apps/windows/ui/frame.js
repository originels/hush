// The top of the window, in the place of a title bar: it moves the window, and has the buttons of the system
// (app/src/frame.rs says which, where, and whether the page rounds its corners).

const frame_ = $("frame"), own = window.__TAURI__.window?.getCurrentWindow();
let maxed = false;
const GLYPHS = {
  minimize: () => "M0 5.5h10",
  maximize: () => maxed ? "M2.5 2V1.5a1 1 0 0 1 1-1h5a1 1 0 0 1 1 1v5a1 1 0 0 1-1 1H8M.5 3.5a1 1 0 0 1 1-1h5a1 1 0 0 1 1 1v5a1 1 0 0 1-1 1h-5a1 1 0 0 1-1-1z" : "M.5 1.5a1 1 0 0 1 1-1h7a1 1 0 0 1 1 1v7a1 1 0 0 1-1 1h-7a1 1 0 0 1-1-1z",
  close: () => "M.5.5l9 9M9.5.5l-9 9",
};
const GLYPH_NAMES = { minimize: () => tr("Réduire la fenêtre"), maximize: () => maxed ? tr("Rétablir la fenêtre") : tr("Agrandir la fenêtre"), close: () => tr("Fermer la fenêtre") };
const GLYPH_ACTS = { minimize: () => own?.minimize(), maximize: () => own?.toggleMaximize(), close: () => own?.close() };

function framed(s) {
  maxed = s.maximized;
  document.documentElement.classList.toggle("rounded", s.round);
  frame_.dataset.style = s.style;
  const bar = names => el("div", "caption", ...names.map(n => {
    const b = el("button", n), drawn = svg("svg", { viewBox: "0 0 10 10", "aria-hidden": "true" });
    drawn.append(svg("path", { d: GLYPHS[n]() }));
    b.append(drawn);
    // like the system's: the keyboard has Alt+F4 and the keys of the desktop
    b.tabIndex = -1;
    b.title = GLYPH_NAMES[n]();
    b.setAttribute("aria-label", b.title);
    b.onclick = GLYPH_ACTS[n];
    return b;
  })), hold = el("div", "hold");
  hold.setAttribute("data-tauri-drag-region", "");
  frame_.replaceChildren(bar(s.start), hold, bar(s.end));
  measure();
}
/** Where the maximize button is, for the snap layouts of Windows 11. */
function measure() {
  const r = frame_.querySelector(".maximize")?.getBoundingClientRect(), k = devicePixelRatio;
  if (r && frame_.dataset.style === "windows") invoke("maximize_at", { x: Math.round(r.left * k), y: Math.round(r.top * k), w: Math.round(r.width * k), h: Math.round(r.height * k) }).catch(() => {});
}
/** The pointer is on it, where the page does not feel it. */
function overMaximize(on) { frame_.querySelector(".maximize")?.classList.toggle("over", on); }
/** An open window of the page takes everything under it out of reach: the frame goes with it. */
function carryFrame() {
  const home_ = [...document.querySelectorAll("dialog[open]")].at(-1) ?? document.body;
  if (frame_.parentNode !== home_) home_.append(frame_);
}
addEventListener("resize", measure);
addEventListener("blur", () => frame_.classList.add("away"));
addEventListener("focus", () => frame_.classList.remove("away"));
invoke("frame").then(framed).catch(() => {});
