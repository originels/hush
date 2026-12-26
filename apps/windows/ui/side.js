// The bar beside a project, what it opens, and the page of its files (Sidebar.swift, AccountPanel.swift, OtherPages.swift
// and InvestigationPage.swift, on the Mac).

let page = "graph", panel = null, face = null;
const side = $("side");
const sideNow = () => memory.get("sidebarSide") ?? (document.documentElement.dir === "rtl" ? "right" : "left");
/** What the bar takes on each side; opened by the pointer, it goes over the page. */
function lanes() {
  const lane = 10 + (memory.get("sidebarPinned", false) ? 236 : 54);
  return sideNow() === "left" ? { l: lane, r: 0 } : { l: 0, r: lane };
}
function turn(p) {
  if (page === p) return;
  page = p;
  closeMenu();
  closeQuick();
  closeValue();
  doneWriting();
  closePicker();
  closeDetails();
  if (p !== "graph") closeFind();
  $("files").hidden = p !== "files";
  $("times").hidden = p !== "times";
  $("places").hidden = p !== "places";
  board.style.visibility = p === "graph" ? "" : "hidden";
  $("over").classList.toggle("files", p !== "graph");
  $("over").classList.toggle("placing", p === "places");
  drawSide();
  if (p === "files") { drawFiles(); $("files").focus(); } else if (p === "times") { showDates(); drawDates(); $("times").focus(); } else if (p === "places") { aroundPlaces(); drawPlaces(); globe.focus({ focusVisible: false }); } else board.focus();
  if (p !== "places") streets.forget();
}

/** One's own picture, or the first letter of the name. */
function portrait(size, corner) {
  const e = el("span", "portrait", face ? "" : (account?.name ?? "?").slice(0, 1).toLocaleUpperCase(lang));
  Object.assign(e.style, { width: size + "px", height: size + "px", fontSize: size * 0.42 + "px", borderRadius: corner ? corner + "px" : "50%" });
  if (face) { const i = new Image(); i.alt = ""; i.src = face; e.append(i); }
  return e;
}
/** « renard#7F3A »: the four characters come from the key, not from the name. */
function handle(who) {
  const [name, end] = [who?.name ?? "", who?.fingerprint ?? ""], e = el("span", "handle", el("bdi", "", name));
  if (end) e.append(el("i", "", "#" + end));
  return e;
}
async function readFace() {
  if (face) URL.revokeObjectURL(face);
  const bytes = await invoke("photo").catch(() => []), n = bytes.byteLength ?? bytes.length;
  face = n ? URL.createObjectURL(new Blob([bytes], { type: "image/jpeg" })) : null;
}
const lockLine = v => el("span", "locked", icon(v?.encrypted ? "lock" : "unlock", 10), el("span", "", [v?.name, v?.encrypted ? tr("Chiffré") : tr("Non chiffré")].join(" · ")));

function drawSide() {
  if (!current) return;
  const { l, r } = lanes(), page_ = $("project");
  const moved = page_.style.getPropertyValue("--l") !== l + "px" || page_.style.getPropertyValue("--r") !== r + "px";
  page_.style.setProperty("--l", l + "px");
  page_.style.setProperty("--r", r + "px");
  side.dataset.side = $("times").dataset.side = sideNow();
  // time goes on behind the bar
  if (moved && page === "times") drawChart();
  if (detailed) seatDetails();
  side.classList.toggle("open", memory.get("sidebarPinned", false) || !!panel || side.matches(".hover"));
  /** `count`: a number, or a few words. `alert`: something there waits for an answer. */
  const row = (symbol, text, act, on, count, alert) => {
    const b = el("button", on ? "on" : "", typeof symbol === "string" ? icon(symbol, 16) : symbol, alert ? el("i", "dot") : "", el("span", "", text), count ? el("small", "", count.toLocaleString(lang)) : "");
    b.title = text;
    b.setAttribute("aria-current", !!on);
    b.onclick = act;
    return b;
  };
  const title = el("strong", "", called), who = el("button", panel === "account" ? "who lit" : "who", portrait(28), el("span", "words", handle(me ?? account), el("span", "locked", icon(vault?.encrypted ? "lock" : "unlock", 9), el("span", "", vault?.name ?? ""))), icon("up", 10));
  title.dir = "auto";
  who.title = tr("Mon compte");
  who.onclick = () => openPanel("account");
  const bin = row("trash", tr("Corbeille"), () => openPanel("trash"), false, trash.length);
  bin.classList.toggle("lit", panel === "trash");
  // by hand, what waits is said instead: drafts, to send, to take in
  const m = byHandNow(), comes = m ? sum(m.incoming, i => i.versions.length) : 0, waits_ = m ? [m.pending && m.pending.toLocaleString(lang), m.to_send.length && "↑" + m.to_send.length, comes && "↓" + comes].filter(Boolean).join("  ") : "";
  const before = row("clock", tr("Journal"), () => openPanel("history"), false, waits_ || versions, comes > 0);
  before.classList.toggle("lit", panel === "history");
  const crew_ = row("person.2", tr("Membres"), () => openPanel("members"), false, crew?.view.members.filter(isIn).length ?? 0, crewWaits());
  crew_.classList.toggle("lit", panel === "members");
  const phase = netPhase(), tor = row(onion(16, phase), netTitle(phase), () => openPanel("tor"), false, netNote(phase));
  tor.classList.toggle("lit", panel === "tor");
  const focused = side.contains(document.activeElement) ? [...side.querySelectorAll("button")].indexOf(document.activeElement) : -1;
  side.replaceChildren(el("header", "", logo(21), el("div", "words", title, el("small", "", `${tr("%lld éléments", items.length)} · ${tr("%lld liens", tree.links.length)}`))), el("hr"),
    row("network", tr("Topologie"), () => { closePanel(); turn("graph"); }, page === "graph"), row("globe", tr("Cartographie"), () => { closePanel(); turn("places"); }, page === "places"), row("calendar", tr("Chronologie"), () => { closePanel(); turn("times"); }, page === "times"), row("explore", tr("Exploration"), () => { if (!writable) return toast(NOT_YOURS); closePanel(); explore(); }, false), row("folder", tr("Médiathèque"), () => { closePanel(); turn("files"); }, page === "files", items.filter(i => i.file).length), before, bin, crew_, el("hr"), tor, who);
  if (focused >= 0) side.querySelectorAll("button")[focused]?.focus();
}
// opens under the pointer, not when it only goes by
let hovering;
function hover(on) {
  clearTimeout(hovering);
  hovering = setTimeout(() => { side.classList.toggle("hover", on); side.classList.toggle("open", on || !!panel || memory.get("sidebarPinned", false)); }, on ? 90 : 220);
}
side.onpointerenter = () => hover(true);
side.onpointerleave = () => hover(false);
side.addEventListener("focusin", () => { if (side.querySelector(":focus-visible")) hover(true); });
side.addEventListener("focusout", e => { if (!side.contains(e.relatedTarget)) hover(false); });
/** Where the bar is, kept on this device. */
function setSide(k, v) {
  memory.set(k, v);
  drawSide();
  if (current) view();
}
const sideMenu = () => [[["left", tr("À gauche"), () => setSide("sidebarSide", "left"), { key: sideNow() === "left" ? "✓" : "" }], ["right", tr("À droite"), () => setSide("sidebarSide", "right"), { key: sideNow() === "right" ? "✓" : "" }]],
  [["sidebar", tr("Garder la barre dépliée"), () => setSide("sidebarPinned", !memory.get("sidebarPinned", false)), { key: memory.get("sidebarPinned", false) ? "✓" : "" }]]];
side.oncontextmenu = e => menu(e.clientX || 60, e.clientY || 60, sideMenu(), [tr("Barre latérale")]);

// ── What opens beside the bar ──
function openPanel(kind) {
  if (panel === kind) return closePanel();
  panel = kind;
  drawPanel();
  drawSide();
}
function closePanel() {
  if (!panel) return false;
  panel = null;
  $("panel").hidden = true;
  $("panel").replaceChildren();
  drawSide();
  return true;
}
function drawPanel() {
  const box = $("panel"), again = !box.hidden && box.classList.contains(panel), at = document.activeElement;
  // drawn again: the same button keeps the focus, a box being written its text and its cursor, a list its place
  const spots = "button, input, select", held = again && box.contains(at) ? { keep: at.dataset.keep, n: [...box.querySelectorAll(spots)].indexOf(at), from: at.selectionStart, to: at.selectionEnd } : null, down = again ? box.querySelector(".list")?.scrollTop : 0;
  box.className = `float ${panel}`;
  box.replaceChildren(...{ account: accountPanel, history: historyPanel, trash: trashPanel, members: membersPanel, tor: torPanel }[panel]());
  box.dataset.side = sideNow();
  box.hidden = false;
  if (down) box.querySelector(".list").scrollTop = down;
  if (held) {
    const e = held.keep ? box.querySelector(`[data-keep="${held.keep}"]`) : box.querySelectorAll(spots)[held.n];
    e?.focus({ preventScroll: true, focusVisible: false });
    if (held.keep) e?.setSelectionRange(held.from, held.to);
  }
  // its foot is level with the bar's
  placePanel();
}
/** Level with the bottom of the sidebar, or lower when the panel is too tall to stand there. */
function placePanel() {
  const box = $("panel"), foot = side.getBoundingClientRect().bottom, under = innerHeight - foot;
  // always as tall, its tabs stay under the pointer; below the graph's tools when there is room
  box.style.height = panel === "members" ? Math.max(380, Math.min(500, foot - 66)) + "px" : "";
  box.style.bottom = Math.max(10, Math.min(under, innerHeight - 44 - box.offsetHeight)) + "px";
}
addEventListener("pointerdown", e => { if (panel && !e.target.closest("#panel, #side, #menu, dialog, #toast")) closePanel(); }, true);
function accountPanel() {
  const line = (symbol, text, act, danger) => { const b = el("button", danger ? "line danger" : "line", icon(symbol, 14), el("span", "", text)); b.onclick = act; return b; };
  const out = line("exit", tr("Sortir du projet"), backHome, true);
  out.title = tr("Revient à la liste de tes projets. Rien n'est supprimé.");
  return [el("header", "", portrait(38, 9), el("div", "words", handle(me ?? account), lockLine(vault))), el("hr"), line("gear", tr("Réglages"), () => { closePanel(); settings(); }), el("hr"), out];
}
async function backHome() {
  closePanel();
  closeDetails();
  // what is being written is waited for: the list shows it
  await pending;
  if (await invoke("unsaved") && !await ask(tr("Des changements ne sont pas enregistrés"), tr("Ils seront perdus si tu continues."), tr("Sortir du projet"))) return;
  const v = await invoke("projects");
  leave();
  home(v);
}

// ── The trash ──
let trash = [];
function trashPanel() {
  const said = el("div", "list", ...trash.length ? trash.map(i => {
    const back = action(tr("Récupérer"), "", async () => {
      back.disabled = true;
      // a card alone would stay hidden in a folder that is still in the trash
      const steps = [{ op: "undelete", item: i.uuid }];
      for (let u = trash.find(x => x.uuid === i.folder); u && steps.length < 64 && !steps.some(s => s.item === u.uuid); u = trash.find(x => x.uuid === u.folder)) steps.push({ op: "undelete", item: u.uuid });
      await change(steps);
      if (panel === "trash") drawPanel();
    }), name = el("strong", "", i.title), up = i.folder && [...items, ...trash].find(x => x.uuid === i.folder), sign = el("span", "round", icon(symbol(i), 13));
    name.dir = "auto";
    back.title = tr("Remet la carte dans le projet");
    back.hidden = !writable;
    const e = el("div", "lost", sign, el("div", "words", name, el("small", "", [typeName(i), up && tr("Dans « %@ »", up.title)].filter(Boolean).join(" · "))), back);
    e.style.setProperty("--tint", tint(i));
    return e;
  }) : [nothing("trash", tr("La corbeille est vide"), tr("Rien n'a été retiré de ce projet."))]);
  return [el("header", "title", el("strong", "", tr("Corbeille")), trash.length ? el("small", "", tr("Tout reste récupérable")) : ""), el("hr"), said];
}

// ── The project's files ──
let chosenFile = null, overFile = null;
const filesOf = () => items.filter(i => i.file);
const fileHere = () => overFile ?? chosenFile;
function chooseFile(u) {
  chosenFile = u;
  for (const t of $("files").querySelectorAll(".shelf")) t.classList.toggle("on", t.dataset.id === u);
}
function drawFiles() {
  if (panel) drawPanel();
  if (page !== "files") return;
  // a folder that is not on the graph yet can only be found here
  const list = filesOf(), all = [...items.filter(i => i.kind === "folder" && tree.flags.get(i.uuid)?.aside), ...list], add = () => push("plus", tr("Ajouter des fichiers"), "main", async () => keepFiles(await invoke("pick_files", { images: false }))), box = $("files"), top = box.scrollTop;
  if (!byId(chosenFile)) chosenFile = null;
  overFile = null;
  const about = list.length ? [tr("%lld fichiers", list.length), size(sum(list, i => i.file.size)), called, tr("Espace pour un aperçu")].join(" · ") : called;
  box.replaceChildren(hero(tr("Médiathèque"), about, writable ? add() : ""), all.length ? el("div", "shelves", ...all.map(i => {
    const picture_ = el("div", "face", icon(symbol(i), 34)), name = el("strong", "", i.title), t = el("button", i.uuid === chosenFile ? "shelf on" : "shelf", picture_, name, el("div", "under", el("small", "", i.file ? size(i.file.size) : typeName(i)), writable && !place.has(i.uuid) ? toGraph() : ""));
    name.dir = "auto";
    t.dataset.id = i.uuid;
    t.style.setProperty("--tint", tint(i));
    dress(i, picture_);
    // a second press of Enter opens it, as on the graph
    t.onclick = e => { if (e.target.closest(".to-graph")) setOnGraph(i, true); else if (e.target.closest(".spoil")) uncover(i.uuid); else if (e.target.closest(".watch")) look_(i); else if (e.detail === 0 && chosenFile === i.uuid) openCard(i.uuid); else { chooseFile(i.uuid); if (e.detail === 1) readCard(i.uuid); } };
    t.ondblclick = e => { if (!e.target.closest(".spoil, .watch, .to-graph")) openCard(i.uuid); };
    t.onpointerenter = () => { overFile = i.uuid; };
    t.onpointerleave = () => { overFile = null; };
    t.oncontextmenu = e => { chooseFile(i.uuid); const r = t.getBoundingClientRect(); fileMenu(i, e.clientX || r.left + 20, e.clientY || r.top + 20); };
    return t;
  })) : nothing("clip", tr("Aucun fichier"), writable ? tr("Glisse des fichiers ou des dossiers ici : ils sont découpés, compressés et chiffrés dans le coffre.") : "", writable ? add() : ""));
  box.scrollTop = top;
}
function toGraph() {
  const e = el("span", "to-graph", tr("Ajouter au graphe"));
  e.title = tr("Ajouter au graphe");
  return e;
}
function fileMenu(i, x, y) {
  const u = i.uuid, on = place.has(u), see = [...writable ? [[on ? "minus" : "plus", on ? tr("Retirer du graphe") : tr("Ajouter au graphe"), () => setOnGraph(i, !on)]] : [],
    ...i.file ? [["eye", tr("Aperçu"), () => look_(i)], ["open", tr("Ouvrir"), () => openFile(i)], ["export", tr("Exporter…"), () => exportFile(i)]] : [], ["scope", tr("Centrer sur le graphe"), () => bring(u)]];
  menu(x, y, writable ? [[["pencil", tr("Modifier"), () => editCard(i)], ...see], [swatches(i)], [...spoilerLines(i), ["bookmark", i.starred ? tr("Retirer des favoris") : tr("Mettre en favori"), () => change([{ op: "update", item: u, patch: { starred: !i.starred } }])]], [["trash", tr("Mettre à la corbeille"), () => toTrash(u), { danger: true }]]] : [see], [typeName(i), i.title]);
}
$("files").tabIndex = -1;
addEventListener("resize", () => { if (current) view(); if (panel) drawPanel(); });
