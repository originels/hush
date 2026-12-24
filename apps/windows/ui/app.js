// Hush for Windows: opens a vault and shows its projects; edit.js changes them. The graph follows the Mac app
// (apps/mac/Sources/Views/GraphView.swift): same sizes, same places, same links.
// What a vault holds is always written with textContent: never read as HTML.
const { invoke } = window.__TAURI__.core;
const $ = id => document.getElementById(id);

// ── Texts, in the language of the system ──
const lang = (() => {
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
  if (typeof t === "object") t = t[plural.select(args[0])] ?? t.other;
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
document.querySelectorAll("[data-tr]").forEach(e => { e.textContent = tr(e.dataset.tr); });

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
  const gone = () => { if (d.isConnected) { d.remove(); left(d.returnValue); } };
  d.close = value => { shut.call(d, value); gone(); };
  d.addEventListener("cancel", e => { e.preventDefault(); d.close(); });
  d.addEventListener("close", gone);
  document.body.append(d);
  d.showModal();
  return d;
}
function action(text, name, act) {
  const b = el("button", "button " + name, text);
  b.type = "button";
  b.onclick = act;
  return b;
}
function closer(act) {
  const b = el("button", "tool", icon("close", 13));
  b.type = "button";
  b.title = tr("Fermer");
  b.setAttribute("aria-label", tr("Fermer"));
  b.onclick = act;
  return b;
}
function show(page) { for (const p of ["welcome", "home", "project"]) $(p).hidden = p !== page; }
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

// ── Opening ──
/** This device's account, which signs the changes. None until the first one. */
let account = null;
let path = null, header = null, keyfile = null, busy = false;

function choose(p) {
  return attempt(async () => {
    const i = await invoke("info", { path: p });
    // not a vault to work in: its projects are added to one
    if (i.header.purpose !== "vault") return arrive(i);
    path = p; header = i.header; keyfile = null;
    if (!header.encrypted) return await open(null);
    $("file").textContent = i.name;
    $("password").placeholder = tr("Mot de passe");
    $("password").setAttribute("aria-label", tr("Mot de passe"));
    $("password").value = "";
    $("keyfile").hidden = !header.keyfile;
    $("keyfile").textContent = tr("Choisir le fichier clé…");
    $("start").hidden = true;
    $("unlock").hidden = false;
    $("password").focus();
  });
}
async function open(password) {
  $("open").disabled = true;
  $("open").textContent = tr("Ouverture…");
  try {
    home(await invoke("open", { path, password, keyfile }));
    account = await invoke("account");
    reset();
    arrived();
  } finally {
    $("open").disabled = false;
    $("open").textContent = tr("Ouvrir");
  }
}
function reset() {
  $("password").value = "";
  $("unlock").hidden = true;
  $("start").hidden = false;
  $("wrong").textContent = "";
}
async function attempt(what) {
  if (busy) return;
  busy = true;
  $("wrong").textContent = "";
  try { await what(); } catch (e) {
    $("wrong").textContent = e?.code === "bad_credentials" && !header?.keyfile ? tr("Ce mot de passe n'ouvre pas ce fichier.") : wrong(e);
    $("password").select();
  } finally { busy = false; }
}
$("pick").onclick = async () => { const p = await invoke("pick", { keyfile: false }); if (p) choose(p); };
$("keyfile").onclick = async () => {
  const p = await invoke("pick", { keyfile: true });
  if (p) { keyfile = p; $("keyfile").textContent = p.split(/[\\/]/).pop(); }
};
$("cancel").onclick = reset;
$("unlock").onsubmit = e => { e.preventDefault(); attempt(() => open($("password").value)); };

// ── Projects ──
function home(vault) {
  $("vault").textContent = vault.name;
  $("about").textContent = `${vault.encrypted ? tr("chiffré") : tr("non chiffré")} · ${vault.projects.length ? tr("%lld projets.", vault.projects.length) : tr("Aucun projet pour l'instant")}`;
  const list = [...vault.projects].sort((a, b) => (b.overview?.changed ?? "").localeCompare(a.overview?.changed ?? ""));
  $("projects").replaceChildren(...list.map(p => {
    const o = p.overview, about = el("div", "about", el("strong", "", p.title));
    if (o) {
      const what = [tr("%lld éléments", o.items.length)];
      if (o.tree.links?.length) what.push(tr("%lld liens", o.tree.links.length));
      if (o.members > 1) what.push(tr("%lld membres", o.members));
      about.append(el("span", "", what.join(" · ")), el("em", "", tr("Modifié %@", ago(o.changed))));
    }
    const tile = el("button", "tile", el("div", "map", o ? preview(o) : ""), about);
    tile.onclick = () => project(p);
    return tile;
  }));
  show("home");
}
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
$("lock").append(icon("lock", 14), tr("Verrouiller"));
$("lock").onclick = async () => {
  if (await invoke("unsaved") && !await ask(tr("Des changements ne sont pas enregistrés"), tr("Ils seront perdus si tu continues."), tr("Verrouiller"))) return;
  await invoke("close");
  // nothing of the vault stays behind
  $("projects").replaceChildren();
  $("vault").textContent = $("about").textContent = "";
  path = header = keyfile = null;
  show("welcome");
};

// ── What the project says of its graph (Tree, in Models.swift) ──
const SETTINGS = ["picture", "size", "faces", "flags", "report"];
const DRAWN = ["ink", "marker", "label", "sticky", "area", "box", "oval"];
const LEAST = { w: 170, h: 73 };
function read(tree) {
  const t = { links: tree.links ?? [], layout: new Map(Object.entries(tree.layout ?? {})), sizes: new Map(), faces: new Map(), flags: new Map(), marks: [], pictures: new Map() };
  const good = m => m && typeof m.type === "string" && [m.x, m.y, m.w, m.h].every(Number.isFinite);
  const all = Object.values(tree.board ?? {}).filter(good).sort((a, b) => (a.z ?? 0) - (b.z ?? 0) || (a.id < b.id ? -1 : 1));
  for (const m of all) {
    if (DRAWN.includes(m.type)) t.marks.push(m);
    if (!m.item || !SETTINGS.includes(m.type)) continue;
    // the Mac writes identifiers in capitals
    const u = m.item.toLowerCase();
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
for (const [a, b] of [["domain", "domaine"], ["email", "e-mail"], ["phone", "téléphone"], ["place", "lieu"]]) types.set(a, types.get(b));
const names = new Map([...Object.keys(DATA.types), ...Object.keys(DATA.fields), ...Object.keys(DATA.brands)].map(k => [k.toLowerCase(), k]));

function look(f) {
  const end = f.name.includes(".") ? f.name.split(".").pop().toLowerCase() : "";
  for (const k in ENDINGS) if (ENDINGS[k].split(" ").includes(end)) return LOOKS[k];
  if (f.mime.startsWith("image/")) return LOOKS.image;
  if (f.mime === "application/pdf") return LOOKS.pdf;
  return LOOKS[["text", "audio", "video"].find(k => f.mime.startsWith(k + "/"))] ?? LOOKS.other;
}
function tint(i) {
  return COLORS[i.color] ?? { link: "#5ec8e5", image: LOOKS.image[1], text: "#f5b544", file: i.file ? look(i.file)[1] : LOOKS.other[1] }[i.kind] ?? COLORS.blue;
}
const isCustom = i => i.kind === "entity" && (!i.entity_type || i.entity_type.toLowerCase() === "autre");
function symbol(i) {
  if (i.kind === "file" && i.file) return look(i.file)[0];
  if (i.kind !== "entity") return { folder: "folder", image: "photo", file: "doc", text: "text", link: "link" }[i.kind];
  const t = (i.entity_type ?? "autre").toLowerCase();
  return types.get(t) ?? brands.get(t) ?? "nodes";
}
function typeName(i) {
  if (isCustom(i)) return tr("Nœud personnalisé");
  if (!i.entity_type) return { folder: tr("Dossier"), image: tr("Image"), file: tr("Fichier"), text: tr("Note"), link: tr("Lien"), entity: tr("Entité") }[i.kind];
  const t = i.entity_type.toLowerCase(), alias = { domain: "domaine", email: "e-mail", phone: "téléphone", place: "lieu" }[t] ?? t;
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
  const list = (i.fields ?? []).filter(f => f.value);
  const out = list.map(f => { const face = faces[f.name] ?? {}, label = face.name ?? fieldName(f.name, list); return { label, value: short(f.value, label), face, icon: fieldIcon(f.name, f.value) }; });
  const c = caption(i);
  if (c) out.splice(Math.min(i.file ? out.length : i.url_at ?? out.length, out.length), 0, { label: faces[""]?.name ?? tr("Lien"), value: i.url ? short(i.url, "") : c, face: faces[""] ?? {}, icon: "link" });
  const seen = out.filter(r => !r.face.hidden);
  return [...seen.filter(r => r.face.key), ...seen.filter(r => !r.face.key)];
}
function cardSize(i, t) {
  const own = t.sizes.get(i.uuid);
  if (own) return own;
  const s = summary(i);
  if (i.kind === "entity") return { w: 220, h: 73 + rows(i, t.faces.get(i.uuid) ?? {}).slice(0, 9).reduce((h, r) => h + (r.face.style === "large" ? 34 : 25), 0) + (s ? 40 : 0) };
  if (i.kind === "folder" || i.file) return { w: 216, h: 148 };
  return { w: 216, h: 60 + (s ? 38 : 0) + (caption(i) ? 23 : 0) };
}

function round(i, size) { return el("span", "round", icon(symbol(i), size)); }
function card(i) {
  const s = cardSize(i, tree), at = place.get(i.uuid), faces = tree.faces.get(i.uuid) ?? {}, words = summary(i);
  const links = tree.links.filter(l => l.from === i.uuid || l.to === i.uuid).length;
  const extra = [i.starred ? el("span", "star", "★") : "", links ? el("span", "count", String(links)) : ""];
  const title = el("strong", "", i.title);
  title.dir = "auto";
  let e;
  if (i.kind === "entity") {
    const lines = rows(i, faces).map(r => {
      const v = el("span", "value " + (["badge", "large", "code"].includes(r.face.style) ? r.face.style : ""), r.face.masked ? "••••••••" : r.value);
      if (FACES[r.face.color]) { v.style.setProperty("--own", FACES[r.face.color]); v.style.color = FACES[r.face.color]; }
      return el("div", r.face.style === "large" ? "line large" : "line", r.face.key ? el("span", "star", "★") : icon(r.icon, 9), el("span", "label", r.label), v);
    });
    e = el("button", "card entity",
      el("span", "head", round(i, 12), el("span", "words", title, el("small", "", typeName(i))), extra[0]),
      el("div", "lines", ...lines, words ? el("div", "words-of", words) : ""),
      el("div", "foot", tr("Personnalisé")));
  } else if (i.kind === "folder" || i.file) {
    const face = el("div", "face", icon(symbol(i), 34)), files = items.filter(x => x.folder === i.uuid && x.file);
    const about = i.kind === "folder" ? (files.length ? `${tr("%lld fichiers", files.length)} · ${size(files.reduce((n, x) => n + x.file.size, 0))}` : tr("Aucun fichier")) : caption(i);
    e = el("button", "card file", face, el("div", "under", el("span", "words", title, el("small", "", about)), ...extra));
    if (i.file?.mime.startsWith("image/")) picture(i, face);
  } else {
    e = el("button", "card plain", el("span", "head", round(i, 16), el("span", "words", el("span", "kind", typeName(i)), title), ...extra),
      words ? el("div", "words-of", words) : "", i.url ? el("div", "where", icon("link", 10), el("span", "", short(i.url, ""))) : "");
  }
  Object.assign(e.style, { left: at.x + "px", top: at.y + "px", width: s.w + "px", height: s.h + "px" });
  e.style.setProperty("--tint", tint(i));
  e.dataset.id = i.uuid;
  return e;
}

// Pictures are read one after the other, once each, and let go when the project closes.
let queue = Promise.resolve(), made = new Map();
function picture(i, face) {
  const inv = current, show = url => { const img = new Image(); img.alt = ""; img.draggable = false; img.src = url; return img; };
  const have = made.get(i.file.sha256);
  if (have) return face.replaceChildren(show(have));
  queue = queue.then(async () => {
    if (current !== inv) return;
    let url = made.get(i.file.sha256);
    if (!url) {
      const bytes = await invoke("picture", { inv, item: i.uuid });
      if (current !== inv) return;
      url = URL.createObjectURL(new Blob([bytes], { type: i.file.mime }));
    }
    const img = show(url);
    // a format this system cannot show keeps its icon
    await img.decode();
    made.set(i.file.sha256, url);
    face.replaceChildren(img);
  }).catch(() => {});
}

// ── The graph ──
let current = null, tree, items = [], cards = [], place = new Map(), selected = null, arrow = null, zoom = 1, pan = { x: 0, y: 0 };
const board = $("board"), world = $("world");
const byId = u => items.find(i => i.uuid === u);

async function project(p) {
  if (busy) return;
  busy = true;
  try {
    const d = await invoke("project", { inv: p.uuid });
    leave();
    current = p.uuid;
    $("name").textContent = p.title;
    show("project");
    begin(d);
    paint(d);
    board.focus();
    fit();
  } catch (e) {
    $("about").textContent = wrong(e);
  } finally { busy = false; }
}
/** Draws the project as the vault says it is, without moving the view. */
function paint(d) {
  items = d.items;
  tree = read(d.tree);
  // the file keeps the arrows of a card in the trash, for when it comes back
  tree.links = tree.links.filter(l => byId(l.from) && byId(l.to));
  cards = shown(tree, items);
  place = positions(tree, cards);
  const focused = document.activeElement?.closest?.(".card")?.dataset.id;
  $("cards").replaceChildren(...cards.map(card));
  if (focused) cardOf(focused)?.focus();
  const behind = m => ["area", "box", "oval"].includes(m.type);
  $("behind").replaceChildren(...tree.marks.filter(behind).map(mark));
  $("front").replaceChildren(...tree.marks.filter(m => !behind(m)).map(mark));
  $("empty").textContent = writable ? tr("Double-clique n'importe où pour ajouter une carte.") : tr("Vide pour l'instant");
  $("empty").hidden = cards.length + tree.marks.length > 0;
  if (arrow && !tree.links.some(l => same(l, arrow))) arrow = null;
  select(byId(selected) ? selected : null, arrow);
}
const cardOf = u => $("cards").querySelector(`[data-id="${u}"]`);
const same = (a, b) => a && b && a.from === b.from && a.to === b.to;
function leave() {
  made.forEach(url => URL.revokeObjectURL(url));
  made = new Map();
  current = selected = arrow = null;
  items = []; cards = [];
  for (const id of ["cards", "behind", "front", "names", "links", "details"]) $(id).replaceChildren();
}

function smooth(pts) {
  if (pts.length < 3) return `M${pts[0]}L${pts.at(-1)[0] + (pts.length < 2 ? 0.1 : 0)},${pts.at(-1)[1]}`;
  let d = "M" + pts[0];
  for (let i = 1; i < pts.length - 1; i++) d += `Q${pts[i]} ${(pts[i][0] + pts[i + 1][0]) / 2},${(pts[i][1] + pts[i + 1][1]) / 2}`;
  return d + "L" + pts.at(-1);
}
function mark(m) {
  const stroke = m.type === "ink" || m.type === "marker", e = el("div", "mark " + m.type);
  Object.assign(e.style, { left: m.x + "px", top: m.y + "px", width: m.w + "px", height: m.h + "px" });
  e.style.setProperty("--tint", COLORS[m.color] ?? { sticky: COLORS.amber, marker: COLORS.amber, area: COLORS.grey }[m.type] ?? "#e1e3e6");
  if (stroke) {
    const pts = (m.points ?? []).filter(p => p.length === 2 && p.every(Number.isFinite)), s = svg("svg", { width: m.w, height: m.h });
    if (pts.length) s.append(svg("path", { d: smooth(pts), "stroke-width": m.type === "ink" ? 2.4 : 18, "stroke-opacity": m.type === "ink" ? 1 : 0.38 }));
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
    const some = selected || arrow, on = arrow ? same(l, arrow) : selected && (l.from === selected || l.to === selected), light = some ? (on ? 0.9 : 0.35) : 0.85;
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
    // wider than what is seen, to be easy to click
    hits.push(svg("path", { d: g.d, class: "hit", "data-link": n, stroke: "transparent", "stroke-width": 16 / zoom }));
    if (l.label) {
      const e = el("button", on ? "on" : "", l.label);
      Object.assign(e.style, { left: g.mid.x + "px", top: g.mid.y + "px", opacity: some && !on ? 0.35 : 1 });
      e.dataset.link = n;
      e.tabIndex = -1;
      labels.push(e);
    }
  });
  all.replaceChildren(defs, ...out, ...hits);
  $("names").replaceChildren(...labels);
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
  if (drawn !== zoom) { drawn = zoom; drawLinks(); }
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
  const W = board.clientWidth, H = board.clientHeight;
  zoom = Math.min(1.15, Math.max(0.3, Math.min((W - 140) / Math.max(1, x1 - x0), (H - 140) / Math.max(1, y1 - y0))));
  pan = { x: W / 2 - (x0 + x1) / 2 * zoom, y: H / 2 - (y0 + y1) / 2 * zoom };
  view();
}

/** Selects a card, an arrow, or nothing. */
function select(u, link = null) {
  selected = u;
  arrow = link;
  const near = new Set(link ? [link.from, link.to] : [u]);
  if (u) for (const l of tree.links) { if (l.from === u) near.add(l.to); if (l.to === u) near.add(l.from); }
  for (const c of $("cards").children) {
    c.classList.toggle("on", c.dataset.id === u);
    c.classList.toggle("dim", (u !== null || link !== null) && !near.has(c.dataset.id));
  }
  drawLinks();
  if (link) arrowDetails(tree.links.find(l => same(l, link)));
  else details(u && byId(u));
}
function details(i) {
  const box = $("details");
  box.hidden = !i;
  box.classList.remove("link");
  if (!i) return box.replaceChildren();
  const close = closer(() => select(null)), list = el("dl", ""), part = (t, ...x) => [el("h3", "", t), ...x];
  const line = (n, v, code) => { if (v) list.append(el("div", "", el("dt", "", n), el("dd", code ? "code" : "", v))); };
  const facts = (i.fields ?? []).filter(f => f.value);
  for (const f of facts) line(fieldName(f.name, facts), f.value);
  line(tr("Lien"), i.url);
  line(tr("Source"), i.source);
  line(tr("Étiquettes"), (i.tags ?? []).join(", "));
  if (i.file) { line(tr("Fichier"), `${i.file.name} · ${size(i.file.size)}`); line("SHA-256", i.file.sha256, true); }
  const title = el("h2", "", i.title);
  title.dir = "auto";
  box.replaceChildren(el("header", "", el("div", "", title, el("span", "soft", typeName(i))), close), list);
  if (i.text) { const t = el("p", "text", i.text); t.dir = "auto"; box.append(...part(tr("Note"), t)); }
  const links = tree.links.filter(l => l.from === i.uuid || l.to === i.uuid);
  if (links.length) box.append(...part(tr("Liens"), ...links.map(l => {
    const o = byId(l.from === i.uuid ? l.to : l.from), b = el("button", "other", el("span", "", l.from === i.uuid ? "→" : "←"), el("span", "to", o?.title ?? "?"), el("small", "", l.label));
    b.onclick = () => o && reveal(o.uuid);
    return b;
  })));
  if (writable) box.append(el("footer", "", action(tr("Modifier"), "main", () => editCard(i)), action(tr("Relier"), "", () => connect(i.uuid)), remove(() => toTrash(i.uuid), tr("Mettre à la corbeille"))));
  box.scrollTop = 0;
}
function reveal(u) {
  const p = place.get(u);
  // an item in a folder has no card here
  if (!p) return;
  pan = { x: (board.clientWidth - 334) / 2 - p.x * zoom, y: board.clientHeight / 2 - p.y * zoom };
  view();
  select(u);
}

button("back", "back", tr("Projets"), async () => {
  // what is being written is waited for: the list shows it
  await pending;
  leave();
  home(await invoke("projects"));
});
button("less", "minus", tr("Réduire"), () => setZoom(zoom / 1.2));
button("more", "plus", tr("Agrandir"), () => setZoom(zoom * 1.2));
button("fit", "fit", tr("Tout voir"), fit);
$("percent").title = tr("Revenir à 100 %");
$("percent").onclick = () => setZoom(1);

// a card reached with the keyboard
$("cards").addEventListener("click", e => { const c = e.target.closest(".card"); if (!c || e.detail !== 0) return; if (selected === c.dataset.id && writable) editCard(byId(selected)); else select(c.dataset.id); });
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
  if ($("project").hidden || document.querySelector("dialog[open]")) return;
  if (e.target.matches("input, textarea")) { if (e.key === "Escape") board.focus(); return; }
  if (e.key === "Escape") return editing(e) || (selected || arrow ? select(null) : $("back").click());
  if (editing(e)) return e.preventDefault();
  if (!e.ctrlKey && !e.metaKey) return;
  const act = { "+": () => setZoom(zoom * 1.2), "=": () => setZoom(zoom * 1.2), "-": () => setZoom(zoom / 1.2), 0: () => setZoom(1), 9: fit }[e.key];
  if (act) { e.preventDefault(); act(); }
});
// the web view's own menu (reload, save as…) has nothing to do here
addEventListener("contextmenu", e => { if (!e.target.closest("input, textarea, #details")) e.preventDefault(); });

