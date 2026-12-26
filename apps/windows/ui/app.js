// Hush for Windows and Linux: the page's small pieces, and the graph of a project. It follows the Mac app
// (apps/mac/Sources/Views): same sizes, same places, same links. welcome.js and projects.js come before a project;
// edit.js, files.js and graph.js change it; side.js and settings.js are around it.
// What a vault holds is always written with textContent: never read as HTML.
const { invoke } = window.__TAURI__.core;
const $ = id => document.getElementById(id);

/** What this device remembers of the screens: never what a vault holds. */
const memory = {
  get(k, other = null) { try { return JSON.parse(localStorage.getItem(k)) ?? other; } catch { return other; } },
  set(k, v) { if (v === null) localStorage.removeItem(k); else localStorage.setItem(k, JSON.stringify(v)); },
};

// ── Texts, in the language chosen in the settings, else the system's ──
const lang = (() => {
  const own = memory.get("lang");
  if (own === "fr" || DATA.lang[own]) return own;
  for (const l of navigator.languages) {
    const [a] = l.toLowerCase().split("-");
    const code = a === "pt" ? "pt-BR" : a === "zh" ? "zh-Hans" : a;
    if (code === "fr" || DATA.lang[code]) return code;
  }
  return "en";
})();
const texts = DATA.lang[lang] || {}, plural = new Intl.PluralRules(lang);
function tr(key, ...args) {
  let t = texts[key] ?? key;
  if (typeof t === "object") t = t[plural.select(args.find(a => typeof a === "number") ?? 0)] ?? t.other;
  let i = 0;
  return t.replace(/%(?:(\d)\$)?(?:lld|@)/g, (_, n) => { const a = args[n ? n - 1 : i++]; return typeof a === "number" ? a.toLocaleString(lang) : a; });
}
/** The core writes « kind : detail » for some errors: both halves are looked up. */
function wrong(e) {
  const m = e?.message ?? String(e);
  if (texts[m]) return texts[m];
  const cut = m.indexOf(" : "), kind = m.slice(0, cut + 3) + "%@";
  return cut > 0 && texts[kind] ? tr(kind, tr(m.slice(cut + 3))) : m;
}
document.documentElement.lang = lang;
document.documentElement.dir = lang === "ar" || lang === "fa" ? "rtl" : "ltr";

// ── Small pieces ──
function el(tag, name, ...inside) {
  const e = document.createElement(tag);
  if (name) e.className = name;
  e.append(...inside.filter(x => x != null && x !== ""));
  return e;
}
function svg(tag, attrs) {
  const e = document.createElementNS("http://www.w3.org/2000/svg", tag);
  for (const k in attrs) e.setAttribute(k, attrs[k]);
  return e;
}
/** An icon by the Mac's name for it, or a service's logo (« logo:github »). */
function icon(name, size) {
  if (name.startsWith("logo:")) {
    const e = el("span", "brand");
    e.style.width = e.style.height = size * 1.1 + "px";
    e.style.maskImage = `url("gen/logos/${name.slice(5)}.svg")`;
    return e;
  }
  const n = name.replace(/\.fill$/, ""), s = svg("svg", { class: "icon", width: size, height: size, viewBox: "0 0 24 24", "aria-hidden": "true" });
  s.append(svg("path", { d: ICONS[SAME[n] ?? n] ?? ICONS.text }));
  return s;
}
function button(id, symbol, help, action) {
  $(id).append(icon(symbol, 15));
  $(id).title = help;
  $(id).setAttribute("aria-label", help);
  $(id).onclick = action;
}
/** A window over the page. Escape closes it; a click outside does not, so nothing typed is lost by mistake.
 *  It leaves the page as soon as it closes: the browser may tell of it much later. `left`: called then, once. */
function sheet(name, left, ...inside) {
  const d = el("dialog", "sheet " + name, ...inside), shut = d.close;
  const gone = () => { if (d.isConnected) { carryFrame(); d.remove(); left(d.returnValue); } };
  d.close = value => { shut.call(d, value); gone(); };
  d.addEventListener("cancel", e => { e.preventDefault(); d.close(); });
  d.addEventListener("close", gone);
  document.body.append(d);
  d.showModal();
  carryFrame();
  return d;
}
function action(text, name, act) {
  const b = el("button", "button " + name, text);
  b.type = "button";
  b.onclick = act;
  return b;
}
/** A button that is only an icon. */
function tool(symbol, help, act, size = 13) {
  const b = el("button", "tool", icon(symbol, size));
  b.type = "button";
  b.title = help;
  b.setAttribute("aria-label", help);
  b.onclick = act;
  return b;
}
const closer = act => tool("close", tr("Fermer"), act, 12);
/** A button of the app: its icon, if any, then its text. */
function push(symbol, text, name, act) {
  const b = action("", name, act);
  b.append(icon(symbol, 13), text);
  return b;
}
const heading = text => el("h3", "caps", text);
/** Hush's mark (HushLogo.swift): thicker when small, or the cards would fade away. */
let logos = 0;
function logo(size) {
  const w = size < 32 ? 6 : 4, n = ++logos, s = svg("svg", { class: "logo", width: size, height: size, viewBox: "0 0 100 100", "aria-hidden": "true" });
  const light = (id, x1, x2) => { const g = svg("linearGradient", { id, x1, x2, gradientUnits: "userSpaceOnUse" }); g.append(svg("stop", { "stop-color": "#fff", "stop-opacity": 0.12 }), svg("stop", { offset: 1, "stop-color": "#fff" })); return g; };
  s.append(light(`a${n}`, 73, 42), light(`b${n}`, 27, 58), svg("path", { fill: `url(#a${n})`, d: "M35 34.25h38v5.5H35z" }), svg("path", { fill: `url(#b${n})`, d: "M27 60.25h38v5.5H27z" }),
    ...[8, 73].map(x => svg("rect", { x: x + w / 2, y: 8 + w / 2, width: 19 - w, height: 84 - w, rx: 9.5 - w / 2, fill: "#101114", stroke: "#8a9099", "stroke-width": w })),
    svg("path", { fill: "#fff", d: "M26 27.5h3a7 7 0 0 1 7 7v5a7 7 0 0 1-7 7h-3zM74 53.5h-3a7 7 0 0 0-7 7v5a7 7 0 0 0 7 7h3z" }));
  return s;
}
function show(page) {
  for (const p of ["welcome", "home", "project"]) $(p).hidden = p !== page;
  $("toast").hidden = true;
}
const plainText = s => s.normalize("NFD").replace(/\p{M}/gu, "").toLowerCase();
function size(n) {
  const units = ["byte", "kilobyte", "megabyte", "gigabyte", "terabyte"];
  let i = 0;
  while (n >= 1000 && i < 4) { n /= 1000; i++; }
  return new Intl.NumberFormat(lang, { style: "unit", unit: units[i], unitDisplay: i ? "short" : "long", maximumFractionDigits: i < 2 ? 0 : 1 }).format(n);
}
function ago(date) {
  const s = Math.min(0, (new Date(date) - Date.now()) / 1000), f = new Intl.RelativeTimeFormat(lang, { numeric: "auto" });
  for (const [unit, n] of [["year", 31557600], ["month", 2629800], ["week", 604800], ["day", 86400], ["hour", 3600], ["minute", 60]]) {
    if (-s >= n) return f.format(Math.trunc(s / n), unit);
  }
  return f.format(Math.trunc(s), "second");
}

/** This device's account, which signs the changes; the open vault, as it last listed itself. */
let account = null, vault = null, busy = false;

/** The shape of a project's graph: its cards where they are, and the links between them. */
function preview(o) {
  const t = read(o.tree), cards = shown(t, o.items);
  if (!cards.length) return tr("Vide pour l'instant");
  const at = positions(t, cards), xs = [...at.values()].map(p => p.x), ys = [...at.values()].map(p => p.y);
  const x = Math.min(...xs) - 150, y = Math.min(...ys) - 80, w = Math.max(...xs) + 150 - x, h = Math.max(...ys) + 80 - y;
  const k = Math.min(226 / w, 101 / h, 0.2), X = v => 125 + (v - x - w / 2) * k, Y = v => 62 + (v - y - h / 2) * k;
  const s = svg("svg", { viewBox: "0 0 250 125", "aria-hidden": "true" });
  for (const l of t.links) {
    const a = at.get(l.from), b = at.get(l.to);
    if (a && b) s.append(svg("line", { x1: X(a.x), y1: Y(a.y), x2: X(b.x), y2: Y(b.y), stroke: "rgba(255,255,255,.22)" }));
  }
  const cw = Math.max(6, 210 * k), ch = Math.max(4, 84 * k);
  for (const c of cards) {
    const p = at.get(c.uuid);
    s.append(svg("rect", { x: X(p.x) - cw / 2, y: Y(p.y) - ch / 2, width: cw, height: ch, rx: Math.min(4, ch / 3), fill: "#2b2b2b", stroke: "rgba(255,255,255,.3)", "stroke-width": 0.75 }));
  }
  return s;
}
// ── What the project says of its graph (Tree, in Models.swift) ──
const SETTINGS = ["picture", "size", "faces", "flags", "report"];
/** The settings of a card on the graph, by the name the file gives them. */
const markOf = (type, u) => tree.ids.get(type + u) ?? `${type}-${u}`;
const DRAWN = ["ink", "marker", "label", "sticky", "area", "box", "oval"];
/** Under the cards. */
const BEHIND = ["area", "box", "oval"];
const LEAST = { w: 170, h: 73 };
function read(tree) {
  const t = { links: tree.links ?? [], layout: new Map(Object.entries(tree.layout ?? {})), sizes: new Map(), faces: new Map(), flags: new Map(), marks: [], pictures: new Map(), ids: new Map(), report: null };
  const good = m => m && typeof m.type === "string" && [m.x, m.y, m.w, m.h].every(Number.isFinite);
  const all = Object.values(tree.board ?? {}).filter(good).sort((a, b) => (a.z ?? 0) - (b.z ?? 0) || (a.id < b.id ? -1 : 1));
  for (const m of all) {
    if (DRAWN.includes(m.type)) t.marks.push(m);
    if (!m.item || !SETTINGS.includes(m.type)) continue;
    // the Mac writes identifiers in capitals
    const u = m.item.toLowerCase();
    t.ids.set(m.type + u, m.id);
    if (m.type === "report") t.report = u;
    if (m.type === "size") t.sizes.set(u, { w: m.w, h: m.h });
    if (m.type === "faces") t.faces.set(u, m.faces ?? {});
    if (m.type === "flags") t.flags.set(u, { ...t.flags.get(u), ...m.flags });
  }
  // an image laid on the graph by an older version: now the card of its item, at the same place
  for (const m of all) {
    if (m.type !== "picture" || !m.item) continue;
    const u = m.item.toLowerCase();
    t.sizes.set(u, { w: Math.max(LEAST.w, m.w + 12), h: Math.max(112, m.h + 54) });
    t.layout.set(u, { x: m.x + m.w / 2, y: m.y + m.h / 2 });
    t.flags.set(u, { ...t.flags.get(u), shown: true });
    t.pictures.set(u, [...t.pictures.get(u) ?? [], m.id]);
  }
  return t;
}
/** Top-level items, plus anything linked, less what is hidden. */
function shown(t, items) {
  const linked = new Set(t.links.flatMap(l => [l.from, l.to]));
  return items.filter(i => { const f = t.flags.get(i.uuid); return !f?.hidden && (!i.folder || linked.has(i.uuid) || f?.shown); });
}
/** Saved places, and free ones for the cards that have none yet. */
function positions(t, items) {
  const out = new Map(), taken = [...t.layout.values()];
  let slot = 0;
  for (const i of items) {
    let p = t.layout.get(i.uuid);
    if (!p) {
      do { p = { x: 160 + slot % 4 * 300, y: 110 + Math.floor(slot / 4) * 160 }; slot++; } while (taken.some(q => Math.abs(q.x - p.x) < 290 && Math.abs(q.y - p.y) < 120));
      taken.push(p);
    }
    out.set(i.uuid, { x: p.x, y: p.y });
  }
  return out;
}

// ── What a card shows ──
const COLORS = { blue: "#4c9bff", violet: "#a78bfa", green: "#34d399", amber: "#f5b544", red: "#ff6b6b", grey: "#9aa1ac" };
const FACES = { amber: "#e2b53e", green: "#5bc469", blue: "#4c84f0", pink: "#db5599", red: "#de524c" };
const LOOKS = { image: ["photo", "#a78bfa"], pdf: ["doc.text", "#ff6b6b"], table: ["table", "#34d399"], text: ["doc.text", "#f5b544"], audio: ["waveform", "#4cc3a5"], video: ["film", "#f472b6"], archive: ["archive", "#d6a371"], other: ["doc", "#9aa1ac"] };
const ENDINGS = { table: "csv tsv xls xlsx ods numbers", archive: "zip rar 7z tar gz tgz bz2 xz zst dmg", audio: "mp3 m4a aac wav aif aiff caf flac ogg opus amr", video: "mp4 mov m4v avi mkv webm 3gp", text: "doc docx odt rtf pages txt md json xml html log yml yaml" };
const lower = o => new Map(Object.entries(o).map(([k, v]) => [k.toLowerCase(), v]));
const brands = new Map(Object.entries(DATA.brands).map(([k, v]) => [k.toLowerCase(), "logo:" + v]));
const types = lower(DATA.types), fields = lower(DATA.fields);
for (const [a, b] of [["domain", "domaine"], ["email", "e-mail"], ["phone", "téléphone"], ["place", "lieu"], ["trip", "trajet"]]) types.set(a, types.get(b));
const names = new Map([...Object.keys(DATA.types), ...Object.keys(DATA.fields), ...Object.keys(DATA.brands)].map(k => [k.toLowerCase(), k]));

function lookOf(f) {
  const end = f.name.includes(".") ? f.name.split(".").pop().toLowerCase() : "";
  for (const k in ENDINGS) if (ENDINGS[k].split(" ").includes(end)) return LOOKS[k];
  if (f.mime.startsWith("image/")) return LOOKS.image;
  if (f.mime === "application/pdf") return LOOKS.pdf;
  return LOOKS[["text", "audio", "video"].find(k => f.mime.startsWith(k + "/"))] ?? LOOKS.other;
}
function tint(i) {
  return COLORS[i.color] ?? { entity: "#c9ccd2", folder: "#c9ccd2", link: "#9aa1ac", image: LOOKS.image[1], text: "#f5b544", file: i.file ? lookOf(i.file)[1] : LOOKS.other[1] }[i.kind] ?? "#c9ccd2";
}
const isCustom = i => i.kind === "entity" && (!i.entity_type || i.entity_type.toLowerCase() === "autre");
function symbol(i) {
  if (i.kind === "file" && i.file) return lookOf(i.file)[0];
  if (i.kind !== "entity") return { folder: "folder", image: "photo", file: "doc", text: "text", link: "link" }[i.kind];
  const t = (i.entity_type ?? "autre").toLowerCase();
  return types.get(t) ?? brands.get(t) ?? "nodes";
}
function typeName(i) {
  if (isCustom(i)) return tr("Nœud personnalisé");
  if (!i.entity_type) return { folder: tr("Dossier"), image: tr("Image"), file: tr("Fichier"), text: tr("Note"), link: tr("Lien"), entity: tr("Entité") }[i.kind];
  const t = i.entity_type.toLowerCase(), alias = { domain: "domaine", email: "e-mail", phone: "téléphone", place: "lieu", trip: "trajet" }[t] ?? t;
  if (brands.has(t)) return names.get(t);
  const s = tr(names.get(alias) ?? i.entity_type);
  return s.length <= 3 ? s.toUpperCase() : s[0].toUpperCase() + s.slice(1);
}
const base = n => n.replace(/(.) #[0-9]+$/, "$1");
const known = n => { const k = base(n.trim()).toLowerCase(); return fields.get(k) ?? brands.get(k); };
/** « Adresse IP », or « Adresse IP #1 » when there is another. */
function fieldName(name, among) {
  const twins = among.filter(f => base(f.name).toLowerCase() === base(name).toLowerCase());
  const n = twins.length > 1 ? twins.findIndex(f => f.name === name) + 1 : 0, b = base(name);
  if (!known(name)) return n ? `${b} #${n}` : name;
  return tr(names.get(b.trim().toLowerCase()) ?? b) + (n ? ` #${n}` : "");
}
/** Its own icon for a known name, else what a word of the name says, else what the value looks like. */
function fieldIcon(name, value) {
  const k = known(name);
  if (k) return k;
  const words = plainText(name).split(/[^\p{L}\p{N}]+/u).filter(Boolean), line = ` ${words.join(" ")} `;
  const b = Object.keys(DATA.brands).find(b => b.length > 3 && !DATA.everyday.includes(b) && line.includes(` ${b.toLowerCase()} `));
  if (b) return "logo:" + DATA.brands[b];
  const hint = DATA.hints.find(([list]) => list.some(w => words.includes(w)));
  if (hint) return hint[1];
  if (/^[a-z][a-z0-9+.-]*:\/\/\S+$/i.test(value)) return "link";
  if (/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value)) return "envelope";
  if (/^@\S+$/.test(value)) return "at";
  if (/^\d{1,3}(\.\d{1,3}){3}(:\d+)?$/.test(value)) return "network";
  return "text";
}
/** A web address in a small space: its site, or only the page beside a detail named after the service. */
function short(value, label) {
  const m = value.trim().match(/^https?:\/\/(?:[^/?#@]*@)?(?:www\.)?([^/?#]+)([^#]*)/i);
  if (!m) return value;
  const host = m[1].toLowerCase(), rest = m[2].replace(/\/+(?=\?|$)/, "").replace(/[\p{Cc}\p{Cf}]/gu, ""), logo = brands.get(label.toLowerCase())?.slice(5);
  return logo && rest && host.split(".").slice(-2)[0] === logo ? rest : host + rest;
}
function caption(i) {
  if (i.file) return `${size(i.file.size)} · ${i.file.name.includes(".") ? i.file.name.split(".").pop().toUpperCase() : i.file.mime}`;
  if (i.url) { try { return new URL(i.url).hostname || i.url; } catch { return i.url; } }
  return null;
}
/** The words of a note, without their Markdown signs. */
function summary(i) {
  const lines = (i.text ?? "").trim().split("\n").filter(Boolean);
  if (lines[0] === i.title) lines.shift();
  return lines.map(l => l.replace(/^#{1,6} /, "").replace(/\*{1,2}([^*]+)\*{1,2}/g, "$1")).join(" ");
}
/** The lines of an entity's card: key facts first, without what is hidden. */
function rows(i, faces) {
  const list = (i.fields ?? []).filter(f => f.value), told = hasClock(i, faces) ? clockFields(i) : [], trip = isTrip(i.entity_type);
  const out = list.filter(f => !told.includes(f.name)).map(f => { const face = faces[f.name] ?? {}, label = face.name ?? fieldName(f.name, list); return { name: f.name, label, value: trip && f.name === "Transport" ? WAYS[wayOf(list)][1]() : short(f.value, label), face, icon: fieldIcon(f.name, f.value), url: face.masked ? null : webOf(f) }; });
  const c = caption(i);
  if (c) out.splice(Math.min(i.file ? out.length : i.url_at ?? out.length, out.length), 0, { label: faces[""]?.name ?? tr("Lien"), value: i.url ? short(i.url, "") : c, face: faces[""] ?? {}, icon: "link", name: i.url ? "" : null, url: i.url && !faces[""]?.masked ? web(i.url, true) : null });
  const seen = out.filter(r => !r.face.hidden);
  return [...seen.filter(r => r.face.key), ...seen.filter(r => !r.face.key)];
}
function cardSize(i, t) {
  const own = t.sizes.get(i.uuid);
  if (own) return own;
  const s = summary(i);
  if (i.kind === "entity") return { w: 220, h: 73 + (hasClock(i) ? CLOCK : 0) + rows(i, t.faces.get(i.uuid) ?? {}).slice(0, 9).reduce((h, r) => h + (r.face.style === "large" ? 34 : 25), 0) + (s ? 40 : 0) };
  if (i.kind === "folder" || i.file) return { w: 216, h: 148 };
  return { w: 216, h: 60 + (s ? 38 : 0) + (caption(i) ? 23 : 0) };
}

function round(i, size) { return el("span", "round", icon(symbol(i), size)); }
function card(i) {
  const s = cardSize(i, tree), at = place.get(i.uuid), faces = tree.faces.get(i.uuid) ?? {}, words = summary(i);
  const links = tree.links.filter(l => l.from === i.uuid || l.to === i.uuid).length;
  const away = tree.links.filter(l => (l.from === i.uuid || l.to === i.uuid) && tree.flags.get(l.from === i.uuid ? l.to : l.from)?.hidden).length;
  const extra = [tree.flags.get(i.uuid)?.locked ? icon("lock", 10) : "", i.starred ? el("span", "star", "★") : "", links ? el("span", "count", String(links)) : ""];
  const title = el("strong", "", i.title);
  title.dir = "auto";
  let e;
  if (i.kind === "entity") {
    const unseen = Object.values(faces).filter(f => f.hidden).length;
    const lines = rows(i, faces).map(r => {
      const v = el("span", "value " + (["badge", "large", "code"].includes(r.face.style) ? r.face.style : ""), r.face.masked ? "••••••••" : r.value), part = r.face.style === "bar" && !r.face.masked ? partOf(r.value) : null;
      if (r.name !== null) { v.dataset.value = r.name; if (writable) v.title = tr("Clique pour modifier"); }
      if (part !== null) { const full = el("i", ""); full.style.width = part * 100 + "%"; v.prepend(el("i", "gauge", full)); }
      if (FACES[r.face.color]) { v.style.setProperty("--own", FACES[r.face.color]); v.style.color = FACES[r.face.color]; }
      return el("div", r.face.style === "large" ? "line large" : "line", r.face.key ? el("span", "star", "★") : icon(r.icon, 9), el("span", "label", r.label), v, r.url ? leads(r.url) : "");
    });
    e = el("button", "card entity",
      el("span", "head", faceOf(i, 12, 38), el("span", "words", title, el("small", "", typeName(i))), ...extra.slice(0, 2)),
      hasClock(i) ? clockFace(i) : "",
      el("div", "lines", ...lines, words ? el("div", "words-of", words) : ""),
      el("div", "foot", el("span", "", tr("Personnalisé")), edits[i.uuid] ? el("span", "", tr("Modifié · %lld", edits[i.uuid])) : "", unseen ? unveil(unseen) : "", el("span", "gap"), away ? el("span", "away", icon("eyeoff", 9), String(away)) : ""));
  } else if (i.kind === "folder" || i.file) {
    const face = el("div", "face", icon(symbol(i), 34)), files = i.kind === "folder" ? held(i.uuid) : [];
    const about = i.kind === "folder" ? (files.length ? `${tr("%lld fichiers", files.length)} · ${size(files.reduce((n, x) => n + x.file.size, 0))}` : tr("Aucun fichier")) : caption(i);
    e = el("button", "card file", face, el("div", "under", el("span", "words", title, el("small", "", about)), ...extra));
    dress(i, face);
  } else {
    e = el("button", "card plain", el("span", "head", faceOf(i, 16, 36), el("span", "words", el("span", "kind", typeName(i)), title), ...extra),
      words ? el("div", "words-of", words) : "", i.url ? el("div", "where", icon("link", 10), el("span", "", short(i.url, ""))) : "");
  }
  Object.assign(e.style, { left: at.x + "px", top: at.y + "px", width: s.w + "px", height: s.h + "px" });
  e.style.setProperty("--tint", tint(i));
  e.dataset.id = i.uuid;
  return e;
}

// Pictures are read one after the other, once each, and let go when the project closes.
let queue = Promise.resolve(), made = new Map();
/** The spoilers looked at since the project was opened. */
const opened = new Set();
const isSpoiler = u => !!tree.flags.get(u)?.spoiler, isCovered = u => isSpoiler(u) && !opened.has(u);
/** The picture of a file, blurred for a spoiler. The first child of a face is what it shows. */
function dress(i, face) {
  if (!i.file) return;
  const kind = shownAs(i.file);
  if (kind === "image" || kind === "video" && i.file.size <= 64 << 20) picture(i, face);
  veil(i, face);
}
function veil(i, face) {
  const on = isCovered(i.uuid);
  face.classList.toggle("veiled", on);
  face.querySelectorAll(".spoil, .watch").forEach(e => e.remove());
  if (on) return face.append(cover("span"));
  if (shownAs(i.file) !== "video" || !face.querySelector("img")) return;
  const start = el("span", "watch", icon("start", 18));
  start.title = tr("Lire la vidéo");
  face.append(start);
}
function cover(tag) {
  const e = el(tag, "spoil", el("span", "", icon("eyeoff", 12), tr("Spoiler")));
  e.title = tr("Clique pour voir");
  return e;
}
/** Shows a spoiler, or blurs it again, wherever the file is seen. */
function uncover(u, on = true) {
  if (on) opened.add(u); else opened.delete(u);
  for (const f of document.querySelectorAll(`[data-id="${u}"] > .face`)) veil(byId(u), f);
}
const spoilerLines = i => !i.file || !writable ? [] : [
  ...isSpoiler(i.uuid) && !isCovered(i.uuid) ? [["drop", tr("Flouter à nouveau"), () => uncover(i.uuid, false)]] : [],
  ["drop", isSpoiler(i.uuid) ? tr("Retirer le spoiler") : tr("Mettre en spoiler"), () => { opened.delete(i.uuid); setFlags([i.uuid], f => ({ ...f, spoiler: !f.spoiler })); }],
];
const happens = (e, name) => new Promise((ok, no) => {
  const late = setTimeout(no, 15000);
  e.addEventListener(name, () => { clearTimeout(late); ok(); }, { once: true });
  e.addEventListener("error", () => { clearTimeout(late); no(); }, { once: true });
});
const videoType = f => f.mime.startsWith("video/") && f.mime !== "video/quicktime" ? f.mime : ending(f) === "webm" ? "video/webm" : "video/mp4";
/** A picture from near the beginning of a video, where it is seldom black. */
async function still(bytes, f) {
  const v = document.createElement("video"), url = URL.createObjectURL(new Blob([bytes], { type: videoType(f) }));
  try {
    v.muted = true;
    v.preload = "auto";
    const ready = happens(v, "loadeddata");
    v.src = url;
    await ready;
    const there = happens(v, "seeked");
    v.currentTime = Number.isFinite(v.duration) ? Math.min(1, v.duration / 10) : 0;
    await there;
    const k = Math.min(1, 640 / Math.max(v.videoWidth, v.videoHeight)), c = document.createElement("canvas");
    c.width = Math.max(1, Math.round(v.videoWidth * k));
    c.height = Math.max(1, Math.round(v.videoHeight * k));
    c.getContext("2d").drawImage(v, 0, 0, c.width, c.height);
    return await new Promise((ok, no) => c.toBlob(b => b ? ok(b) : no(), "image/jpeg", 0.85));
  } finally {
    v.removeAttribute("src");
    v.load();
    URL.revokeObjectURL(url);
  }
}
function picture(i, face) {
  const inv = current, video = shownAs(i.file) === "video", show = url => { const img = new Image(); img.alt = ""; img.draggable = false; img.src = url; return img; };
  const have = made.get(i.file.sha256);
  if (have) return face.firstChild.replaceWith(show(have));
  queue = queue.then(async () => {
    if (current !== inv) return;
    let url = made.get(i.file.sha256);
    if (!url) {
      const bytes = await invoke(video ? "content" : "picture", { inv, item: i.uuid });
      if (current !== inv) return;
      const seen = video ? await still(bytes, i.file) : new Blob([bytes], { type: i.file.mime });
      if (current !== inv) return;
      url = URL.createObjectURL(seen);
    }
    const img = show(url);
    // a format this system cannot show keeps its icon
    await img.decode();
    made.set(i.file.sha256, url);
    face.firstChild.replaceWith(img);
    if (byId(i.uuid)) veil(i, face);
  }).catch(() => {});
}

// ── The graph ──
let current = null, called = "", tree, items = [], cards = [], place = new Map(), edits = {}, me = null, selected = null, arrow = null, zoom = 1, pan = { x: 0, y: 0 };
/** Several cards at once, with the drawings that go along; the card whose links alone are seen. */
let picked = new Set(), pickedMarks = new Set(), focusOn = null;
const board = $("board"), world = $("world");
const byId = u => items.find(i => i.uuid === u);

async function project(p) {
  if (busy) return;
  busy = true;
  try {
    const d = await invoke("project", { inv: p.uuid });
    leave();
    current = p.uuid;
    called = p.title;
    show("project");
    turn("graph");
    begin(d);
    paint(d);
    readCrew();
    board.focus();
    fit();
  } catch (e) {
    toast(wrong(e));
  } finally { busy = false; }
}
/** Draws the project as the vault says it is, without moving the view. */
function paint(d) {
  items = d.items;
  trash = d.trash;
  edits = d.edits;
  me = d.me;
  versions = d.versions;
  marks_ = d.tags ?? {};
  clashes = d.conflicts;
  hand = d.manual;
  tree = read(d.tree);
  // the file keeps the arrows of a card in the trash, for when it comes back
  tree.links = tree.links.filter(l => byId(l.from) && byId(l.to));
  cards = shown(tree, items);
  place = positions(tree, cards);
  const focused = document.activeElement?.closest?.(".card")?.dataset.id;
  $("cards").replaceChildren(...cards.map(card));
  if (focused) cardOf(focused)?.focus();
  $("behind").replaceChildren(...tree.marks.filter(m => BEHIND.includes(m.type)).map(mark));
  $("front").replaceChildren(...tree.marks.filter(m => !BEHIND.includes(m.type)).map(mark));
  $("empty").textContent = writable ? tr("Double-clique n'importe où pour ajouter une carte.") : tr("Vide pour l'instant");
  $("empty").hidden = cards.length + tree.marks.length > 0;
  if (arrow && !tree.links.some(l => same(l, arrow))) arrow = null;
  for (const u of picked) if (!place.has(u)) picked.delete(u);
  for (const u of pickedMarks) if (!tree.marks.some(m => m.id === u)) pickedMarks.delete(u);
  if (!byId(focusOn)) focusOn = null;
  select(byId(selected) ? selected : null, arrow, true);
  pinCards();
  around();
}
const cardOf = u => $("cards").querySelector(`[data-id="${u}"]`);
const same = (a, b) => a && b && a.from === b.from && a.to === b.to;
function leave() {
  made.forEach(url => URL.revokeObjectURL(url));
  made = new Map();
  opened.clear();
  current = selected = arrow = focusOn = me = null;
  picked.clear();
  pickedMarks.clear();
  forgetAround();
  forgetCrew();
  items = []; cards = []; trash = [];
  for (const id of ["cards", "behind", "front", "names", "links", "details"]) $(id).replaceChildren();
}

function smooth(pts) {
  if (pts.length < 3) return `M${pts[0]}L${pts.at(-1)[0] + (pts.length < 2 ? 0.1 : 0)},${pts.at(-1)[1]}`;
  let d = "M" + pts[0];
  for (let i = 1; i < pts.length - 1; i++) d += `Q${pts[i]} ${(pts[i][0] + pts[i + 1][0]) / 2},${(pts[i][1] + pts[i + 1][1]) / 2}`;
  return d + "L" + pts.at(-1);
}
const markTint = m => COLORS[m.color] ?? { sticky: COLORS.amber, marker: COLORS.amber, area: COLORS.grey }[m.type] ?? "#e1e3e6";
function mark(m) {
  const stroke = m.type === "ink" || m.type === "marker", e = el("div", "mark " + m.type);
  e.dataset.id = m.id;
  // it is being written: its own box is over it
  if (scribe?.m.id === m.id) e.style.visibility = "hidden";
  Object.assign(e.style, { left: m.x + "px", top: m.y + "px", width: m.w + "px", height: m.h + "px" });
  e.style.setProperty("--tint", markTint(m));
  if (stroke) {
    const pts = (m.points ?? []).filter(p => p.length === 2 && p.every(Number.isFinite)), s = svg("svg", { width: m.w, height: m.h });
    if (pts.length) s.append(svg("path", { d: smooth(pts), "stroke-width": m.type === "ink" ? 2.4 : 18, "stroke-opacity": m.type === "ink" ? 1 : 0.38 }), svg("path", { d: smooth(pts), class: "touch" }));
    e.append(s);
  } else {
    e.textContent = m.text || (m.type === "area" ? tr("Cadre") : "");
  }
  return e;
}

/** A soft curve between two cards, leaving and arriving square to their sides (geometry, in GraphView.swift). */
function geometry(a, b, both) {
  const dx = b.x - a.x, dy = b.y - a.y, len = Math.max(1, Math.hypot(dx, dy)), ax = dx / len, ay = dy / len, lane = both ? 9 : 0;
  const way = t => ({ x: a.x + dx * t - ay * lane, y: a.y + dy * t + ax * lane });
  // the nearest point of a card's outline, round corners included, and the way out from there
  const outline = (p, r) => {
    const c = Math.min(18, r.w / 2, r.h / 2), clamp = (v, m, half) => Math.max(m - half + c, Math.min(m + half - c, v));
    const x = clamp(p.x, r.x, r.w / 2), y = clamp(p.y, r.y, r.h / 2), vx = p.x - x, vy = p.y - y, d = Math.hypot(vx, vy);
    return d > 0.001 ? { x: x + vx / d * c, y: y + vy / d * c, ox: vx / d, oy: vy / d, away: d - c } : { ...p, ox: 0, oy: 0, away: -c };
  };
  const exit = (r, end) => {
    let low = end, high = 1 - end;
    for (let i = 0; i < 20; i++) { const t = (low + high) / 2; if (outline(way(t), r).away < 0) low = t; else high = t; }
    return high;
  };
  const t = exit(a, 0), u = exit(b, 1);
  if (!(t < u)) return null;
  const s = outline(way(t), a), e = outline(way(u), b), span = Math.hypot(e.x - s.x, e.y - s.y);
  const r1 = span / 2 * Math.max(0.2, s.ox * ax + s.oy * ay), r2 = span / 2 * Math.max(0.2, -e.ox * ax - e.oy * ay);
  const p = [s, { x: s.x + s.ox * r1, y: s.y + s.oy * r1 }, { x: e.x + e.ox * r2, y: e.y + e.oy * r2 }, e];
  const half = 5 * Math.min(Math.max(zoom, 0.6), 1.3) / zoom, plug = [];
  for (let i = -4; i <= 4; i++) { const q = outline({ x: e.x - e.oy * half * i / 4, y: e.y + e.ox * half * i / 4 }, b); plug.push(`${q.x} ${q.y}`); }
  const m = both ? 0.68 : 0.5, n = 1 - m, mix = k => n * n * n * p[0][k] + 3 * n * n * m * p[1][k] + 3 * n * m * m * p[2][k] + m * m * m * p[3][k];
  return { d: `M${s.x} ${s.y}C${p[1].x} ${p[1].y} ${p[2].x} ${p[2].y} ${e.x} ${e.y}`, plug: "M" + plug.join("L"), s, e, mid: { x: mix("x"), y: mix("y") } };
}
function drawLinks() {
  const k = Math.min(Math.max(zoom, 0.6), 1.3) / zoom, all = $("links"), labels = [], out = [], hits = [], defs = svg("defs", {});
  const box = new Map(cards.map(c => { const s = cardSize(c, tree); return [c.uuid, { ...place.get(c.uuid), ...s }]; }));
  tree.links.forEach((l, n) => {
    const a = box.get(l.from), b = box.get(l.to);
    if (!a || !b || a === b) return;
    const g = geometry(a, b, tree.links.some(o => o.from === l.to && o.to === l.from));
    if (!g) return;
    const some = selected || arrow, lit = !focusOn || l.from === focusOn || l.to === focusOn;
    const on = lit && (arrow ? same(l, arrow) : selected && (l.from === selected || l.to === selected)), light = !lit ? 0.08 : some ? (on ? (arrow ? 1 : 0.9) : 0.35) : 0.85;
    const from = on ? tint(byId(l.from)) : "#fff", to = on ? tint(byId(l.to)) : "#fff";
    // dark where it leaves, brighter all the way to a small plug on the card where it arrives
    const fade = (id, x, y) => {
      const f = svg("linearGradient", { id, gradientUnits: "userSpaceOnUse", x1: g.s.x, y1: g.s.y, x2: g.e.x, y2: g.e.y });
      f.append(svg("stop", { "stop-color": from, "stop-opacity": x }), svg("stop", { offset: 1, "stop-color": to, "stop-opacity": y }));
      defs.append(f);
      return `url(#${id})`;
    };
    if (on) out.push(svg("path", { d: g.d, stroke: fade("h" + n, 0.03, 0.2), "stroke-width": 8 * k }));
    out.push(svg("path", { d: g.d, stroke: fade("g" + n, light * (on ? 0.35 : 0.2), light), "stroke-width": (on ? 1.8 : 1.4) * k }),
      svg("path", { d: g.plug, stroke: to, "stroke-opacity": light, "stroke-width": 7 * k }));
    // light runs along what is selected
    if (on) { const run = svg("path", { d: g.d, class: "run", stroke: "#fff", "stroke-opacity": 0.9, "stroke-width": 2.4 * k, "stroke-dasharray": `0.001 ${16 * k}` }); run.style.setProperty("--gap", -16 * k); out.push(run); }
    // wider than what is seen, to be easy to click
    hits.push(svg("path", { d: g.d, class: "hit", "data-link": n, stroke: "transparent", "stroke-width": 16 / zoom }));
    if (l.label) {
      const e = el("button", on ? "on" : "", l.label);
      Object.assign(e.style, { left: g.mid.x + "px", top: g.mid.y + "px", opacity: !lit ? 0.15 : some && !on ? 0.35 : 1 });
      e.dataset.link = n;
      e.tabIndex = -1;
      labels.push(e);
    } else hits.push(svg("circle", { class: "dot", cx: g.mid.x, cy: g.mid.y, r: 4.5 / zoom, fill: "#000", stroke: "#fff", "stroke-width": 1.2 / zoom }));
  });
  all.replaceChildren(defs, ...out, ...hits);
  $("names").replaceChildren(...labels);
  drawMap();
}

let drawn = 0;
function view() {
  world.style.transform = `translate(${pan.x}px, ${pan.y}px) scale(${zoom})`;
  $("percent").textContent = Math.round(zoom * 100) + "%";
  const step = 24 * zoom, dot = (r, a) => `radial-gradient(circle, rgba(255,255,255,${a}) ${r}px, transparent ${r + 0.4}px)`;
  board.style.backgroundImage = `${dot(1.2, 0.09)}, ${dot(0.7, 0.045)}`;
  board.style.backgroundSize = `${step * 5}px ${step * 5}px, ${step}px ${step}px`;
  board.style.backgroundPosition = `${pan.x - step * 2.5}px ${pan.y - step * 2.5}px, ${pan.x - step / 2}px ${pan.y - step / 2}px`;
  // the links keep their thickness on screen
  if (drawn !== zoom) { drawn = zoom; drawLinks(); } else drawMap();
  world.style.setProperty("--k", 1 / zoom);
  placeValue();
}
function setZoom(z, x = board.clientWidth / 2, y = board.clientHeight / 2) {
  const n = Math.min(2.5, Math.max(0.3, z));
  pan = { x: x - (x - pan.x) / zoom * n, y: y - (y - pan.y) / zoom * n };
  zoom = n;
  view();
}
function fit() {
  let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
  const add = (x, y, w, h) => { x0 = Math.min(x0, x); y0 = Math.min(y0, y); x1 = Math.max(x1, x + w); y1 = Math.max(y1, y + h); };
  for (const c of cards) { const p = place.get(c.uuid), s = cardSize(c, tree); add(p.x - s.w / 2, p.y - s.h / 2, s.w, s.h); }
  for (const m of tree.marks) add(m.x, m.y, m.w, m.h);
  if (x0 === Infinity) { zoom = 1; pan = { x: 0, y: 0 }; return view(); }
  // the middle of what the sidebar leaves free
  const { l, r } = lanes(), W = board.clientWidth - l - r, H = board.clientHeight;
  zoom = Math.min(1.15, Math.max(0.3, Math.min((W - 140) / Math.max(1, x1 - x0), (H - 140) / Math.max(1, y1 - y0))));
  pan = { x: l + W / 2 - (x0 + x1) / 2 * zoom, y: H / 2 - (y0 + y1) / 2 * zoom };
  view();
}

/** Selects a card, an arrow, or nothing. `keep`: what was picked together stays. */
function select(u, link = null, keep = false) {
  if (!keep) { picked.clear(); pickedMarks.clear(); }
  selected = u;
  arrow = link;
  // an item in a folder is seen by the folder's card
  const seen = u && anchor(u), near = new Set([focusOn, ...tree.links.flatMap(l => l.from === focusOn ? [l.to] : l.to === focusOn ? [l.from] : [])]);
  for (const c of $("cards").children) {
    const id = c.dataset.id;
    c.classList.toggle("on", id === seen || picked.has(id));
    c.classList.toggle("dim", !!focusOn && !near.has(id));
  }
  for (const m of world.querySelectorAll(".mark")) m.classList.toggle("on", pickedMarks.has(m.dataset.id));
  world.classList.toggle("alone", !!focusOn);
  drawLinks();
  selectedNow();
}
/** Brings a card to the middle and selects it. */
function reveal(u) {
  const p = place.get(u);
  if (!p) return;
  look({ x: p.x, y: p.y });
  select(u);
}
/** Brings a place of the graph to the middle of the view. */
function look(p) {
  pan = { x: board.clientWidth / 2 - p.x * zoom, y: board.clientHeight / 2 - p.y * zoom };
  view();
}

// a card reached with the keyboard
$("cards").addEventListener("click", e => { const c = e.target.closest(".card"); if (!c || e.detail !== 0) return; if (selected === c.dataset.id) openCard(selected); else select(c.dataset.id); });
board.addEventListener("wheel", e => {
  e.preventDefault();
  const r = board.getBoundingClientRect(), unit = e.deltaMode ? 16 : 1;
  if (e.ctrlKey) setZoom(zoom * Math.exp(-Math.max(-60, Math.min(60, e.deltaY * unit)) * 0.006), e.clientX - r.left, e.clientY - r.top);
  else {
    const [x, y] = e.shiftKey && !e.deltaX ? [e.deltaY, 0] : [e.deltaX, e.deltaY];
    pan = { x: pan.x - x * unit, y: pan.y - y * unit };
    view();
  }
}, { passive: false });
// focus must not scroll the board: only the view moves
board.addEventListener("scroll", () => board.scrollTo(0, 0));
addEventListener("keydown", e => {
  // a window over the graph, or a box being typed in, keeps its own keys
  if ($("project").hidden || e.defaultPrevented || document.querySelector("dialog[open]") || e.target.matches("input, textarea")) return;
  if (e.key === "Escape") return void editing(e);
  if (reading(e) || editing(e)) return e.preventDefault();
  if (!e.ctrlKey && !e.metaKey) return;
  const act = { "+": () => setZoom(zoom * 1.2), "=": () => setZoom(zoom * 1.2), "-": () => setZoom(zoom / 1.2), 0: () => setZoom(1) }[e.key];
  if (act && page === "graph") { e.preventDefault(); act(); }
});
// the web view's own menu (reload, save as…) has nothing to do here
addEventListener("contextmenu", e => { if (!e.target.closest("input, textarea, #details")) e.preventDefault(); });

