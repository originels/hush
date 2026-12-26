// What is over a project's graph and how it is used: tools, menus, details, arrows, the small map, laying out the
// cards (GraphView.swift, GraphMenus.swift, GraphLayout.swift and Inspector.swift, on the Mac).

// ── The pointer ──
// To select: a click selects, a drag moves, a drag with Alt pulls an arrow. A drag elsewhere moves the view.
let grab = null, using = "select", from = null;
const free_ = u => writable && place.has(u) && !tree.flags.get(u)?.locked;
const cardAt = (x, y) => document.elementsFromPoint(x, y).find(e => e.classList?.contains("card"))?.dataset.id ?? null;
const inside = e => { const r = board.getBoundingClientRect(); return world_(e.clientX - r.left, e.clientY - r.top); };
function use(t) {
  using = t;
  stopLinking();
  closeValue();
  adding.classList.toggle("on", MORE.some(m => m[0] === t));
  for (const b of $("tools").children) if (b.dataset.tool) { b.classList.toggle("on", b.dataset.tool === t); b.setAttribute("aria-pressed", b.dataset.tool === t); }
  board.dataset.tool = t;
}
function pull(a, p) {
  const c = place.get(a), s = cardSize(byId(a), tree), g = geometry({ ...c, ...s }, { ...p, w: 2, h: 2 }, false), e = $("pulled");
  e.setAttribute("d", g?.d ?? "");
  e.style.strokeWidth = 1.8 / zoom;
}
board.addEventListener("pointerdown", e => {
  if (e.button > 1 || e.target.closest(".rename, .writing, #grip")) return;
  closeQuick();
  closeValue();
  const card = e.target.closest(".card")?.dataset.id ?? null, n = e.target.closest("[data-link]")?.dataset.link, left = e.button === 0;
  if (from && left) { e.preventDefault(); if (card) link(from, card); else stopLinking(); return; }
  if (left && writable && DRAWS.includes(using)) {
    const p = inside(e);
    grab = { way: "draw", x: e.clientX, y: e.clientY, at: p, points: [[p.x, p.y]] };
    sketch(p);
    return board.setPointerCapture(e.pointerId);
  }
  const m = left && writable ? markAt(e.clientX, e.clientY) : null;
  let way = m ? "group" : "view";
  if (left && card && using !== "hand") {
    if (writable && (e.altKey || using === "arrow")) way = "pull";
    else if (picked.has(card) && writable) way = "group";
    else if (free_(card)) way = "card";
  }
  grab = { x: e.clientX, y: e.clientY, pan, card, look: e.target.closest("[data-look]")?.dataset.look, link: n === undefined ? null : tree.links[n], moved: false, way, mark: m, value: e.target.closest("[data-value]")?.dataset.value, go: e.target.closest("[data-open]")?.dataset.open, unveil: e.target.closest(".unveil"), cover: e.target.closest(".spoil"), start: e.target.closest(".watch"), shift: e.shiftKey, at: card && { ...place.get(card) } };
  if (way === "group") {
    const [us, marks] = m && !pickedMarks.has(m.id) ? along(m) : [[...picked], tree.marks.filter(o => pickedMarks.has(o.id))];
    grab.cards = us.filter(free_).map(u => [u, { ...place.get(u) }]);
    grab.marks = marks;
  }
  board.setPointerCapture(e.pointerId);
});
let frame = 0;
function put(u, p) {
  place.set(u, p);
  const c = cardOf(u);
  if (c) Object.assign(c.style, { left: p.x + "px", top: p.y + "px", zIndex: 1 });
}
board.addEventListener("pointermove", e => {
  if (from) return pull(from, inside(e));
  if (!grab) return;
  if (grab.way === "draw") return sketching(e);
  const dx = e.clientX - grab.x, dy = e.clientY - grab.y;
  if (!grab.moved && Math.hypot(dx, dy) < 4) return;
  grab.moved = true;
  if (grab.way === "pull") return pull(grab.card, inside(e));
  board.classList.add("moving");
  if (grab.way === "view") {
    pan = { x: grab.pan.x + dx, y: grab.pan.y + dy };
    return view();
  }
  const go = p => ({ x: p.x + dx / zoom, y: p.y + dy / zoom });
  if (grab.way === "card") put(grab.card, go(grab.at));
  else {
    for (const [u, p] of grab.cards) put(u, go(p));
    for (const m of grab.marks) { const d = markOn(m.id), p = go(m); if (d) Object.assign(d.style, { left: p.x + "px", top: p.y + "px" }); }
  }
  frame ||= requestAnimationFrame(() => { frame = 0; if (current) { drawLinks(); placeGrip(); } });
});
board.addEventListener("pointerup", e => {
  const g = grab;
  if (!g) return;
  grab = null;
  if (g.way === "draw") return drew(g, inside(e));
  if (!g.moved) {
    if (g.mark) pick(g.shift ? picked : [], g.shift ? pickedMarks.has(g.mark.id) ? [...pickedMarks].filter(x => x !== g.mark.id) : [...pickedMarks, g.mark.id] : [g.mark.id]);
    else if (g.go) visit(g.go);
    else if (g.look !== undefined && using !== "hand" && !g.shift) showSight(g.card, g.look);
    else if (g.unveil && writable) unhide(g.card);
    else if (g.cover) uncover(g.card);
    else if (g.start) look_(byId(g.card));
    else if (g.value !== undefined && writable && using === "select" && !g.shift) { select(g.card); openValue(g.card, g.value); }
    else if (g.card && g.shift) toggle(g.card);
    else if (using === "hand") return;
    else if (g.link) select(null, g.link);
    else if (g.card) readCard(g.card); else select(null);
  } else if (g.way === "card") {
    const p = place.get(g.card);
    late = null;
    change(moved(g.card, p.x, p.y));
  } else if (g.way === "group") {
    const dx = (e.clientX - g.x) / zoom, dy = (e.clientY - g.y) / zoom, marks = g.marks.map(m => ({ ...m, x: m.x + dx, y: m.y + dy }));
    late = null;
    change([...g.cards.flatMap(([u]) => moved(u, place.get(u).x, place.get(u).y)), ...marks.length ? [{ op: "board_put", elements: marks }] : []]);
  } else if (g.way === "pull") {
    $("pulled").removeAttribute("d");
    const to = cardAt(e.clientX, e.clientY);
    if (using === "arrow") use("select");
    // in the void: a new card, already linked
    if (to) link(g.card, to); else quickAdd(e.clientX, e.clientY, g.card);
  }
});
board.addEventListener("lostpointercapture", () => {
  // let go by the system in the middle of a drag: the cards go back
  const g = grab?.moved ? grab : null;
  grab = null;
  board.classList.remove("moving");
  $("pulled").removeAttribute("d");
  $("sketch").removeAttribute("d");
  if (g?.way === "card") put(g.card, g.at);
  if (g?.way === "group") { for (const [u, p] of g.cards) put(u, p); refresh(current); }
  if (g) drawLinks();
  if (late && !waiting) { const d = late; late = null; paint(d); }
});
board.addEventListener("dblclick", e => {
  if (e.target.closest(".rename, .writing, #grip, [data-value], [data-open]") || using === "hand" || DRAWS.includes(using)) return;
  const m = writable && markAt(e.clientX, e.clientY);
  if (m) return void (hasWords(m) && writeMark(m));
  const u = cardAt(e.clientX, e.clientY), n = e.target.closest("[data-link]")?.dataset.link;
  if (u) openCard(u); else if (n !== undefined) arrowSheet(tree.links[n]); else if (writable) quickAdd(e.clientX, e.clientY);
});
/** One click on a card opens its details, across from the bar; two change it. */
function readCard(u) {
  if (page === "graph") { select(u); setTimeout(() => uncard(u), 400); }
  openDetails(u);
  pinCards();
}
/** With the keyboard, on the pages that are not the graph, a second press of Enter changes it. */
function clickCard(i, e) { if (e.detail > 1 || !e.detail && detailed === i.uuid) openCard(i.uuid); else readCard(i.uuid); }
/** Once it is sure that no second click comes: the panel does not hide the card that was clicked. */
function uncard(u) {
  const c = cardOf(u)?.getBoundingClientRect(), d = $("details").getBoundingClientRect();
  if (!c || detailed !== u || grab || page !== "graph" || document.querySelector("dialog[open]")) return;
  const by = d.left > innerWidth / 2 ? Math.min(0, d.left - 16 - c.right) : Math.max(0, d.right + 16 - c.left), x = pan.x, t0 = performance.now(), long = calmly.matches ? 1 : 220;
  if (!by) return;
  const step = now => { const t = Math.min(1, (now - t0) / long), was = pan.x; pan = { ...pan, x: x + by * t * (2 - t) }; if (grab) { pan.x = was; return; } view(); if (t < 1) requestAnimationFrame(step); };
  requestAnimationFrame(step);
}
/** Its window; its details when it can only be read. */
function openCard(u) { if (writable) editCard(byId(u)); else openDetails(u); }

// ── Several cards at once ──
function pick(list, marks = []) {
  selected = arrow = null;
  picked = new Set(list);
  pickedMarks = new Set(marks);
  select(null, null, true);
}
function toggle(u) {
  const all = new Set(picked);
  if (selected && place.has(selected)) all.add(selected);
  if (all.has(u)) all.delete(u); else all.add(u);
  pick(all, pickedMarks);
}
const neighbours = u => tree.links.flatMap(l => l.from === u ? [l.to] : l.to === u ? [l.from] : []);
function pickNeighbours(u) {
  const all = new Set([...picked, u]);
  pick([...all, ...[...all].flatMap(neighbours)].filter(x => place.has(x)));
}
const pickAll = () => pick(cards.map(c => c.uuid), tree.marks.map(m => m.id));
async function deleteSelected() {
  if (picked.size || pickedMarks.size) {
    const list = [...picked].filter(free_), marks = [...pickedMarks];
    select(null);
    if (!list.length && !marks.length) return;
    if (await change([...list.map(item => ({ op: "delete", item })), ...marks.length ? [{ op: "board_remove", ids: marks }] : []]) && list.length) toast(tr("Mis à la corbeille : %lld", list.length), tr("Annuler"), () => step("undo"));
  } else if (selected) { if (!tree.flags.get(selected)?.locked) toTrash(selected); } else if (arrow) unlink(arrow);
}

// ── What a card is on the graph: locked, hidden, its size ──
const setting = (type, u, more) => ({ id: markOf(type, u), type, x: 0, y: 0, w: 0, h: 0, item: u, ...more });
/** Changes what these cards are; one that had no place yet keeps the one it is seen at. */
function setFlags(list, f, at = {}) {
  const steps = [];
  for (const u of list) {
    const all = f({ ...tree.flags.get(u) }), flags = Object.fromEntries(Object.entries(all).filter(([, v]) => v));
    if (Object.keys(flags).length) steps.push({ op: "board_put", elements: [setting("flags", u, { flags })] });
    else if (tree.ids.has("flags" + u)) steps.push({ op: "board_remove", ids: [markOf("flags", u)] });
    const p = at[u] ?? (tree.layout.has(u) ? null : place.get(u));
    if (p) steps.push({ op: "move", item: u, x: p.x, y: p.y });
  }
  return change(steps);
}
const brought = (u, f) => ({ ...f, hidden: false, aside: false, shown: !!byId(u)?.folder || f.shown });
/** Puts an item on the graph, at the first free place if it had none, or takes it off. */
const setOnGraph = (i, on) => on ? setFlags([i.uuid], f => brought(i.uuid, f), tree.layout.has(i.uuid) ? {} : { [i.uuid]: positions(tree, [...cards, i]).get(i.uuid) })
  : setFlags([i.uuid], f => ({ ...f, hidden: true, aside: true }));
/** Shows an item on the graph, whatever kept it away, and selects it. */
async function bring(u) {
  turn("graph");
  if (!place.has(u) && writable) await setFlags([u], f => brought(u, f), tree.layout.has(u) ? {} : { [u]: free() });
  if (focusOn && focusOn !== u && !neighbours(focusOn).includes(u)) focusOn = null;
  go(u);
}
/** The corner pulls while the top left stays where it is. `size`: none, the card's own again. */
function resize(u, size) {
  const old = cardSize(byId(u), tree), sizes = new Map(tree.sizes), p = place.get(u);
  if (!size) sizes.delete(u);
  const now = size ?? cardSize(byId(u), { ...tree, sizes });
  return change([size ? { op: "board_put", elements: [setting("size", u, now)] } : { op: "board_remove", ids: [markOf("size", u)] }, { op: "move", item: u, x: p.x + (now.w - old.w) / 2, y: p.y + (now.h - old.h) / 2 }]);
}
const grip = $("grip");
let pulling = null;
function placeGrip() {
  const m = oneMark();
  grip.title = m ? "" : tr("Glisse pour agrandir la carte, double-clic pour sa taille d'origine");
  if (m) {
    grip.hidden = !hasWords(m) || m.type === "label";
    const s = pulling?.now ?? m;
    return void Object.assign(grip.style, { left: m.x + s.w + "px", top: m.y + s.h + "px" });
  }
  const on = selected && place.has(selected) && free_(selected) && !tree.pictures.has(selected);
  grip.hidden = !on;
  if (!on) return;
  const p = place.get(selected), s = pulling?.now ?? cardSize(byId(selected), tree);
  Object.assign(grip.style, { left: (pulling?.x ?? p.x - s.w / 2) + s.w + "px", top: (pulling?.y ?? p.y - s.h / 2) + s.h + "px" });
}
grip.onpointerdown = e => {
  e.stopPropagation();
  grip.setPointerCapture(e.pointerId);
  const m = oneMark();
  if (m) { pulling = { m, from: [e.clientX, e.clientY], now: null }; return; }
  const s = cardSize(byId(selected), tree), p = place.get(selected);
  pulling = { u: selected, s, x: p.x - s.w / 2, y: p.y - s.h / 2, from: [e.clientX, e.clientY], now: null };
};
grip.onpointermove = e => {
  if (!pulling) return;
  if (pulling.m) {
    const { m, from: [x, y] } = pulling;
    pulling.now = { w: Math.max(80, m.w + (e.clientX - x) / zoom), h: Math.max(50, m.h + (e.clientY - y) / zoom) };
    Object.assign(markOn(m.id)?.style ?? {}, { width: pulling.now.w + "px", height: pulling.now.h + "px" });
    return placeGrip();
  }
  const { u, s, x, y } = pulling, now = { w: Math.max(LEAST.w, s.w + (e.clientX - pulling.from[0]) / zoom), h: Math.max(LEAST.h, s.h + (e.clientY - pulling.from[1]) / zoom) };
  pulling.now = now;
  const p = { x: x + now.w / 2, y: y + now.h / 2 };
  place.set(u, p);
  Object.assign(cardOf(u).style, { left: p.x + "px", top: p.y + "px", width: now.w + "px", height: now.h + "px" });
  tree.sizes.set(u, now);
  drawLinks();
  placeGrip();
};
grip.onlostpointercapture = () => {
  const g = pulling;
  pulling = null;
  if (!g?.now) return;
  if (g.m) return void putMarks([{ ...g.m, w: Math.round(g.now.w), h: Math.round(g.now.h) }]);
  const p = place.get(g.u);
  change([{ op: "board_put", elements: [setting("size", g.u, { w: Math.round(g.now.w), h: Math.round(g.now.h) })] }, { op: "move", item: g.u, x: p.x, y: p.y }]);
};
grip.ondblclick = e => { e.stopPropagation(); if (selected && tree.sizes.has(selected)) resize(selected, null); };

/** The name, written on the card itself. */
function rename_(i) {
  const s = cardSize(i, tree), p = place.get(i.uuid), title = cardOf(i.uuid)?.querySelector("strong");
  if (!title) return;
  const box = el("input", "rename"), a = title.getBoundingClientRect(), o = board.getBoundingClientRect(), at = world_(a.left - o.left, a.top - o.top);
  box.value = i.title;
  box.maxLength = 200;
  box.dir = "auto";
  box.setAttribute("aria-label", tr("Renommer"));
  Object.assign(box.style, { left: at.x - 5 + "px", top: at.y - 4 + "px", width: Math.max(90, p.x + s.w / 2 - at.x - 6) + "px" });
  let done = false;
  const end = keep => {
    if (done) return;
    done = true;
    const t = box.value.trim();
    box.remove();
    board.focus();
    if (keep && t && t !== i.title) change([{ op: "update", item: i.uuid, patch: { title: t } }]);
  };
  box.onkeydown = e => { e.stopPropagation(); if (e.key === "Enter") end(true); if (e.key === "Escape") end(false); };
  box.onblur = () => end(true);
  world.append(box);
  box.focus();
  box.select();
}

// ── Right-click ──
let copied = null;
async function copy(text, said) {
  try { await navigator.clipboard.writeText(text); } catch {
    const t = el("textarea", "", "");
    t.value = text;
    document.body.append(t);
    t.select();
    document.execCommand("copy");
    t.remove();
  }
  toast(said);
}
/** Everything the card knows, as Markdown. */
function asText(i) {
  const facts = (i.fields ?? []).filter(f => f.value).map(f => [fieldName(f.name, i.fields), f.value]);
  if (i.url) facts.splice(Math.min(i.url_at ?? facts.length, facts.length), 0, [tr("Lien"), i.url]);
  if (i.file) facts.push([tr("Fichier"), i.file.name]);
  if (i.source) facts.push([tr("Source"), i.source]);
  if (i.tags?.length) facts.push([tr("Étiquettes"), i.tags.join(", ")]);
  return [`## ${i.title}`, `*${typeName(i)}*`, facts.map(([n, v]) => `- **${n}** : ${v}`).join("\n"), i.text].filter(Boolean).join("\n\n");
}
const copyStyle = i => { copied = { color: i.color ?? null, size: tree.sizes.get(i.uuid) ?? null }; toast(tr("Style copié")); };
async function pasteStyle(i) {
  if ((i.color ?? null) !== copied.color) await change([{ op: "update", item: i.uuid, patch: { color: copied.color } }]);
  // a locked card keeps its size
  if (copied.size && free_(i.uuid)) resize(i.uuid, copied.size);
}
async function toReport(i) {
  const at = free(), made = await change([{ op: "report", title: tr("Rapport"), text: asText(i), x: at.x, y: at.y }]);
  if (made) toast(tr("Ajouté au rapport"), tr("Ouvrir"), () => { if (tree.report) { bring(tree.report); openCard(tree.report); } });
}
function cardMenu(i, x, y) {
  const u = i.uuid, flags = tree.flags.get(u) ?? {}, url = web(i.url, true), on = place.has(u);
  const board_ = page === "graph", see = [
    ...i.file ? [["eye", tr("Aperçu"), () => look_(i)], ["doc", tr("Ouvrir le fichier"), () => openFile(i)], ["export", tr("Exporter…"), () => exportFile(i)]] : [],
    ...url ? [["open", tr("Ouvrir le lien"), () => visit(url)]] : [],
  ];
  const look2 = [
    ["sidebar", tr("Afficher les détails"), () => openDetails(u)],
    ...!board_ ? [["scope", tr("Voir sur le graphe"), () => showSame({ project: current, item: u })]] : on ? [["scope", tr("Centrer sur le graphe"), () => look(place.get(u))], ["focus", tr("Isoler ses liens"), () => isolate(u)], ["nodes", tr("Étendre aux voisins"), () => pickNeighbours(u), { key: "N" }]] : [],
  ];
  const words = [["copy", tr("Copier le nom"), () => copy(i.title, tr("Nom copié"))], ...i.file ? [] : [["clipboard", tr("Copier le contenu"), () => copy(asText(i), tr("Contenu copié"))]]];
  const about = [typeName(i), i.title];
  if (!writable) return menu(x, y, [[...see, ...look2, ...words]], about);
  if (!i.file && i.kind !== "folder") look2.unshift(["explore", tr("Explorer cette carte"), () => explore(u)], ["person.crop.circle", tr("Photo de profil"), () => choosePhoto(i)]);
  const style = el("button", "", icon("palette", 14), el("span", "", tr("Style")), icon("down", 10)), colors = swatches(i);
  colors.hidden = true;
  style.setAttribute("role", "menuitem");
  style.onclick = () => { colors.hidden = !colors.hidden; };
  menu(x, y, [
    [["pencil", tr("Modifier"), () => editCard(i)], ...see, style, colors, ...board_ ? [["brush", tr("Copier le style"), () => copyStyle(i), { key: "Ctrl+Alt+C" }]] : [], ...board_ && copied ? [["brush", tr("Coller le style"), () => pasteStyle(i), { key: "Ctrl+Alt+V" }]] : [],
      ...look2, ...board_ ? [["rename", tr("Renommer"), () => rename_(i)]] : [], ["tag", tr("Étiquettes et notes"), () => openDetails(u, true)], ...words, ...board_ ? [["original", tr("Taille d'origine"), () => resize(u, null), { off: flags.locked || !tree.sizes.has(u) }]] : []],
    [...spoilerLines(i), ["report", tr("Ajouter au rapport"), () => toReport(i), { off: tree.report === u }], ...board_ ? [["link", i.file ? tr("Relier la pièce jointe") : tr("Relier la carte"), () => connect(u)]] : [],
      ["bookmark", i.starred ? tr("Retirer des favoris") : tr("Mettre en favori"), () => change([{ op: "update", item: u, patch: { starred: !i.starred } }])],
      ...!board_ ? [] : [[flags.locked ? "unlock" : "lock", flags.locked ? tr("Déverrouiller") : tr("Verrouiller"), () => setFlags([u], f => ({ ...f, locked: !flags.locked }))],
      ["eyeoff", tr("Cacher"), () => { if (focusOn === u) focusOn = null; select(null); setFlags([u], f => ({ ...f, hidden: true })); }]]],
    [["trash", tr("Mettre à la corbeille"), () => toTrash(u), { danger: true, key: board_ ? "⌫" : "", off: flags.locked }]],
  ], about);
}
function boardMenu(x, y, at) {
  const few = cards.length < 2, away = items.filter(i => { const f = tree.flags.get(i.uuid); return f?.hidden && !f.aside; }).map(i => i.uuid);
  const find = [["search", tr("Rechercher"), searchAll], ["finder", tr("Trouver sur le graphe"), openFind, { key: "Ctrl+F" }]];
  const see = [["cursorarrow", tr("Tout sélectionner"), pickAll, { key: "Ctrl+A" }],
    ...away.length && writable ? [["eye", tr("Montrer les cachées · %lld", away.length), () => setFlags(away, f => ({ ...f, hidden: false }))]] : [],
    ["fit", tr("Tout voir"), fit, { key: "0" }], ["map", $("map").hidden ? tr("Afficher la mini-carte") : tr("Cacher la mini-carte"), turnMap]];
  if (!writable) return menu(x, y, [find, see], [tr("Topologie")]);
  menu(x, y, [
    [["note", tr("Pense-bête"), () => writeMark(fresh("sticky", at.x, at.y, 180, 130))], ["letter", tr("Texte"), () => writeMark(fresh("label", at.x, at.y - 11, 24, 22))], ["nodes", tr("Nœud personnalisé"), () => editCard(null, "entity", at)], ["photo", tr("Image"), () => pickFiles(at, true)]], find,
    [...see, ["spread", tr("Écarter les cartes"), () => settleCards(new Map(place), 16, false), { off: few }]],
    [["wand", tr("Ranger"), arrange, { off: few }], ...[["grid", tr("Grille"), "grid"], ["rows", tr("Rangées serrées"), "rows"], ["tree", tr("Hiérarchie verticale"), "down"], ["tree", tr("Hiérarchie horizontale"), "across"], ["network", tr("Arbre en cercle"), "radial"]].map(([s, t, l]) => [s, t, () => lay(l), { off: few }])],
    [["trash", tr("Vider le graphe"), empty, { danger: true, off: !cards.length && !tree.marks.length }]],
  ], [tr("Topologie")]);
}
async function empty() {
  if (!await ask(tr("Vider le graphe ?"), tr("Les cartes affichées vont à la corbeille et les dessins sont effacés. L'historique garde l'état d'avant."), tr("Vider le graphe"), "danger")) return;
  select(null);
  change([...cards.map(c => ({ op: "delete", item: c.uuid })), ...tree.marks.length ? [{ op: "board_remove", ids: tree.marks.map(m => m.id) }] : []]);
}
function isolate(u) {
  focusOn = u;
  select(u);
  toast(tr("Liens de « %@ »", byId(u).title), tr("Tout montrer"), unfocus, unfocus);
}
function unfocus() {
  if (!focusOn) return false;
  focusOn = null;
  $("toast").hidden = true;
  if (current) select(selected, arrow, true);
  return true;
}
board.addEventListener("contextmenu", e => {
  if (e.target.closest(".rename, .writing")) return;
  stopLinking();
  closeQuick();
  closeValue();
  const u = e.target.closest(".card")?.dataset.id, n = e.target.closest("[data-link]")?.dataset.link;
  // with the keyboard, the menu key gives no place
  const r = (e.target === board && selected ? cardOf(selected) ?? board : e.target).getBoundingClientRect(), x = e.clientX || r.left + 20, y = e.clientY || r.top + 20, m = writable && e.clientX ? markAt(e.clientX, e.clientY) : null;
  if (m) return markMenu(m, x, y);
  if (u) { select(u); cardMenu(byId(u), x, y); } else if (n !== undefined) {
    const l = tree.links[n];
    select(null, l);
    menu(x, y, [[["pencil", tr("Modifier"), () => arrowSheet(l)]], writable ? [["trash", tr("Supprimer"), () => unlink(l), { danger: true }]] : []], [tr("Flèche"), l.label]);
  } else boardMenu(x, y, inside(e));
});

// ── Arrows ──
const PRESETS = [tr("résout vers"), tr("appartient à"), tr("possède"), tr("a écrit"), tr("connaît"), tr("utilise"), tr("mentionne"), tr("même personne que"), tr("hébergé par"), tr("publié sur")];
/** The next click on a card draws the arrow. */
function connect(u) {
  turn("graph");
  select(u);
  from = u;
  board.classList.add("linking");
  toast(tr("Clique sur la carte à relier à « %@ »", byId(u).title), null, null, stopLinking);
}
function stopLinking() {
  if (!from) return false;
  from = null;
  board.classList.remove("linking");
  $("toast").hidden = true;
  $("pulled").removeAttribute("d");
  return true;
}
async function link(a, b) {
  stopLinking();
  if (a === b) return;
  const l = { from: a, to: b };
  if (tree.links.some(o => same(o, l)) || await change([{ op: "link", ...l }])) select(null, l);
}
function unlink(l) {
  select(null);
  change([{ op: "unlink", from: l.from, to: l.to }]);
}
/** What an arrow means, in its window. */
function arrowSheet(l) {
  if (!l) return;
  select(null, l);
  const body = el("div", "arrow"), label = el("input");
  let way = { from: l.from, to: l.to }, said = l.label, asked = false;
  const say = text => { label.value = text; if (text !== said) { said = text; change([{ op: "relabel", ...way, label: text }]); } draw(); };
  const end = u => {
    const i = byId(u), b = el("button", "other", icon(symbol(i), 13), el("span", "to", i.title), el("small", "", typeName(i)));
    b.firstChild.style.color = tint(i);
    b.onclick = () => { d.close(); openCard(u); };
    return b;
  };
  const save = action(tr("Enregistrer"), "main", () => say(label.value.trim()));
  Object.assign(label, { value: l.label, dir: "auto", maxLength: 120, placeholder: tr("résout vers, possède, a écrit…"), readOnly: !writable });
  label.setAttribute("aria-label", tr("Ce que la flèche veut dire"));
  label.oninput = () => { save.hidden = label.value.trim() === said; };
  label.onkeydown = e => { if (e.key === "Enter") say(label.value.trim()); };
  function draw() {
    const both = tree.links.some(o => o.from === way.to && o.to === way.from);
    const turned = push("swap", tr("Inverser"), "", async () => { if (await change([{ op: "reverse", ...way }])) { way = { from: way.to, to: way.from }; select(null, way); draw(); } });
    turned.disabled = both;
    if (both) turned.title = tr("il y a déjà une flèche dans l'autre sens");
    save.hidden = label.value.trim() === said;
    body.replaceChildren(el("header", "", icon("right", 11), el("span", "", tr("Flèche")), closer(() => d.close())),
      end(way.from), el("p", "between", el("i", ""), said || tr("sans libellé"), icon("down", 10)), end(way.to),
      heading(tr("Ce que la flèche veut dire")), label,
      ...writable ? [el("div", "chips", ...PRESETS.map(p => action(p, p === said ? "chip on" : "chip", () => say(p)))), save,
        el("footer", "", turned, el("span", "gap"), action(tr("Supprimer"), "danger", () => { asked = true; d.close(); unlink(way); }), action(tr("Fermer"), "main", () => d.close()))] : []);
  }
  draw();
  // closing keeps what was typed
  const d = sheet("arrow-sheet", () => { if (!asked && writable && label.value.trim() !== said) say(label.value.trim()); board.focus(); }, body);
  if (!l.label && writable) label.focus(); else d.focus();
}

// ── Adding ──
let quick = null;
function closeQuick() { if (!quick) return false; quick.remove(); quick = null; return true; }
/** A small box where the pointer is: what it is, its name, Enter. */
function quickAdd(x, y, linkFrom = null) {
  closeQuick();
  const o = board.getBoundingClientRect(), at = world_(x - o.left, y - o.top), box = el("input"), kinds = el("div", "chips"), type = el("button", "pick");
  let kind = "entity", which = "autre";
  const draw = () => {
    kinds.replaceChildren(...[["entity", tr("Entité")], ["text", tr("Note")], ["link", tr("Lien")]].map(([k, t]) => action(t, kind === k ? "chip on" : "chip", () => { kind = k; draw(); box.focus(); })));
    type.hidden = kind !== "entity";
    type.replaceChildren(icon(typeIcon(which), 12), el("span", "", which === "autre" ? tr("Personnalisé / autre") : typeLabel(which)), icon("down", 10));
    box.placeholder = { entity: tr("Nom, domaine, adresse…"), text: tr("Titre"), link: "https://…" }[kind];
  };
  type.onclick = () => typeMenu($("over"), type, which, t => { which = t; draw(); setTimeout(() => box.focus()); });
  Object.assign(box, { maxLength: 200, autocomplete: "off", spellcheck: false, dir: "auto" });
  box.setAttribute("aria-label", tr("Titre"));
  box.onkeydown = async e => {
    if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); closeQuick(); board.focus(); }
    const title = box.value.trim();
    if (e.key !== "Enter" || !title) return;
    e.preventDefault();
    closeQuick();
    board.focus();
    const patch = kind === "entity" ? { title, entity_type: which } : kind === "link" ? { title, url: title } : { title };
    const made = await change([{ op: "add", kind, x: at.x, y: at.y, from: linkFrom, patch }]);
    if (made?.length) select(made[0]);
  };
  quick = el("div", "quick float", kinds, type, box, el("small", "", linkFrom ? tr("Sera reliée à la carte d'origine · Entrée pour ajouter") : tr("Entrée pour ajouter · Échap pour annuler")));
  draw();
  const over = $("over"), v = over.getBoundingClientRect();
  over.append(quick);
  quick.style.left = Math.max(8, Math.min(x - v.left, v.width - 268)) + "px";
  quick.style.top = Math.max(8, Math.min(y - v.top, v.height - quick.offsetHeight - 8)) + "px";
  box.focus();
}
/** A list to choose an item from, with a box to filter it. */
let picker = null;
function closePicker() { if (!picker) return false; picker.remove(); picker = null; return true; }
/** `first`: a line that makes a card instead, [its icon, its name, what it is, what it does]. */
function pickItem(prompt, none, list, take, first) {
  closePicker();
  closeFind();
  const box = el("input"), rows = el("div", "list");
  let found = [];
  Object.assign(box, { placeholder: prompt, autocomplete: "off", spellcheck: false });
  box.setAttribute("aria-label", prompt);
  const done = i => { closePicker(); board.focus(); if (i) take(i); };
  const draw = () => {
    const words = plainText(box.value).split(/\s+/).filter(Boolean);
    found = list.filter(i => { const t = plainText([i.title, typeName(i), i.text, i.url, i.source, i.file?.name, ...i.tags ?? [], ...(i.fields ?? []).flatMap(f => [fieldName(f.name, i.fields), f.value])].filter(Boolean).join("\n")); return words.every(w => t.includes(w)); });
    const make = first && el("button", "", el("span", "square", icon(first[0], 13)), el("span", "words", el("strong", "", first[1]), el("small", "", first[2])));
    if (make) make.onclick = () => { done(); first[3](); };
    rows.replaceChildren(...!list.length && make ? [] : found.length ? found.slice(0, 200).map(i => {
      const b = el("button", "", el("span", "square", icon(symbol(i), 13)), el("span", "words", el("strong", "", i.title), el("small", "", i.file ? caption(i) : typeName(i))));
      b.style.setProperty("--tint", tint(i));
      b.onclick = () => done(i);
      return b;
    }) : [el("p", "soft", list.length ? tr("Rien trouvé") : none)]);
    // after the cards once some were looked for
    if (make && words.length) rows.append(make); else if (make) rows.prepend(make);
  };
  box.oninput = draw;
  picker = el("div", "picker float", el("div", "top", icon("search", 13), box, closer(() => done())), rows);
  picker.onkeydown = e => {
    const all = [...rows.querySelectorAll("button")], n = all.indexOf(document.activeElement), d = { ArrowDown: 1, ArrowUp: -1 }[e.key];
    if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); done(); }
    if (e.key === "Enter" && e.target === box && all[0]) { e.preventDefault(); all[0].click(); }
    if (d && all.length) { e.preventDefault(); if (n + d < 0) box.focus(); else all[Math.min(all.length - 1, n + d)].focus(); }
  };
  draw();
  $("over").append(picker);
  box.focus();
}
const searchAll = () => pickItem(tr("Rechercher dans le projet"), tr("Vide pour l'instant"), items, i => bring(i.uuid));
const pickAttached = () => pickItem(tr("Chercher un fichier"), tr("Aucun fichier dans ce projet. Ajoute-les dans la Médiathèque."), items.filter(i => i.file), i => bring(i.uuid));

// ── The details of a card, beside the graph ──
let detailed = null, unsaidDetails = null;
/** Closing keeps what was typed. */
function closeDetails(keep = true) {
  if (!detailed) return false;
  if (keep) unsaidDetails?.();
  detailed = unsaidDetails = null;
  viewed = { card: null, line: null };
  pictured = null;
  $("details").hidden = true;
  $("details").replaceChildren();
  seatDetails();
  if (current) pinCards();
  // nothing of the streets stays
  if (page !== "places") streets.forget();
  return true;
}
/** Across from the bar on the page of the dates, over their list; on the globe, under the place it was clicked in. */
function seatDetails() {
  const box = $("details"), times = page === "times", s = box.style;
  $("places").classList.toggle("reading", page === "places" && !!detailed);
  if (!times && page !== "places") return void Object.assign(s, { left: "", right: "", top: "", maxHeight: "" });
  const left = times ? sideNow() === "right" : document.documentElement.dir === "rtl", place_ = $("places").querySelector("aside");
  const top = times ? 104 : 104 + (place_ ? place_.offsetHeight + 10 : 0), bottom = times ? dateList.offsetHeight + 30 : 72;
  Object.assign(s, { left: left ? "20px" : "auto", right: left ? "auto" : "20px", top: `${top}px`, maxHeight: `calc(100% - ${top + bottom}px)` });
}
/** It may come over the card that was clicked: a second click still goes to the card. */
let settling = 0;
function letThrough() {
  const c = $("details").classList;
  c.add("settling");
  clearTimeout(settling);
  settling = setTimeout(() => c.remove("settling"), 500);
}
function openDetails(u, writing = false) {
  if (detailed && detailed !== u) unsaidDetails?.();
  const i = byId(u), box = $("details");
  if (!i) return closeDetails(false);
  if (!detailed && page !== "graph") letThrough();
  detailed = u;
  unsaidDetails = null;
  // its map is closed until one asks for it
  if (viewed.card !== u) viewed = { card: null, line: null };
  const pic = el("span", "square", icon(symbol(i), 14)), title = el("strong", "", i.title), body = el("div", "body");
  title.dir = "auto";
  box.style.setProperty("--tint", tint(i));
  box.classList.toggle("across", sideNow() === "right");
  const line = (name, value, sign, url, field) => {
    const v = el("span", "said", value), l = el("div", "fact", el("small", "", icon(sign, 10), name), v);
    v.dir = "auto";
    if (field) l.dataset.line = field;
    if (tree.faces.get(u)?.[field ?? ""]?.masked && field !== undefined) {
      const b = el("button", "", "••••••••");
      b.type = "button";
      b.title = tr("Afficher les détails");
      b.setAttribute("aria-label", b.title);
      b.onclick = () => v.replaceChildren(value);
      v.replaceChildren(b);
    }
    if (url) { const b = tool("upright", `${tr("Ouvrir dans le navigateur")}\n${url}`, () => visit(url), 10); l.firstChild.append(b); }
    body.append(l);
  };
  const facts = (i.fields ?? []).filter(f => f.value).map(f => [fieldName(f.name, i.fields), f.value, fieldIcon(f.name, f.value), webOf(f), f.name]);
  if (i.url) facts.splice(Math.min(i.url_at ?? facts.length, facts.length), 0, [tr("Lien"), i.url, "link", web(i.url, true), ""]);
  const explored = !i.file && i.kind !== "folder";
  if (explored && photoOf(i)) body.append(photoButton(i));
  for (const f of facts) line(...f);
  if (i.source) line(tr("Source"), i.source, "quote", web(i.source, false, true));
  if (i.file) line(tr("Fichier"), i.file.name, "doc");
  body.append(...folderParts(i));
  const tags = el("input"), notes = el("textarea");
  Object.assign(tags, { value: (i.tags ?? []).join(", "), placeholder: tr("Séparés par des virgules"), dir: "auto", readOnly: !writable });
  Object.assign(notes, { value: i.text ?? "", dir: "auto", readOnly: !writable });
  const list = () => tags.value.split(",").map(t => t.trim()).filter(Boolean);
  const patch = () => ({ ...JSON.stringify(list()) !== JSON.stringify(i.tags ?? []) ? { tags: list() } : {}, ...notes.value !== (i.text ?? "") ? { text: notes.value || null } : {} });
  const save = action(tr("Enregistrer"), "main", () => unsaidDetails());
  const changed = () => { save.hidden = !Object.keys(patch()).length; };
  unsaidDetails = () => { const p = patch(); if (writable && byId(u) && Object.keys(p).length) { i.tags = list(); i.text = notes.value || null; changed(); change([{ op: "update", item: u, patch: p }]); } };
  tags.oninput = notes.oninput = changed;
  tags.setAttribute("aria-label", tr("Étiquettes"));
  notes.setAttribute("aria-label", tr("Notes"));
  tags.onkeydown = e => { if (e.key === "Enter") unsaidDetails(); };
  changed();
  if (explored && writable) body.append(push("explore", tr("Explorer cette carte"), "", () => explore(u)));
  body.append(heading(tr("Étiquettes")), tags, heading(tr("Notes")), notes, save);
  const links = tree.links.filter(l => l.from === u || l.to === u);
  if (links.length) body.append(heading(tr("Liens")), ...links.map(l => {
    const out = l.from === u, other = out ? l.to : l.from, b = el("button", "way", icon(out ? "right" : "left", 10), l.label ? el("small", "", l.label) : "", el("span", "", byId(other)?.title ?? "?"));
    b.onclick = () => page === "graph" ? bring(other) : readCard(other);
    return b;
  }));
  const top = box.querySelector(".body")?.scrollTop ?? 0;
  box.replaceChildren(el("div", "top"), el("div", "told_", el("header", "", pic, el("div", "words", title, el("small", "", typeName(i))), writable ? tool("pencil", tr("Modifier"), () => editCard(byId(u))) : "", closer(() => { closeDetails(); if (page === "graph") board.focus(); })), body));
  box.hidden = false;
  fillSights();
  seatDetails();
  body.scrollTop = top;
  if (writing) tags.focus();
}
/** After the selection changed: the panel follows it, unless one is writing in it. */
function selectedNow() {
  placeGrip();
  if (!detailed) return;
  const u = page === "graph" ? selected ?? detailed : detailed;
  if (!byId(u)) return closeDetails(false);
  if (u === detailed && ($("details").contains(document.activeElement) && document.activeElement.matches("input, textarea"))) return;
  openDetails(u);
}

// ── Laying out the cards ──
const sizeOf = u => cardSize(byId(u), tree);
function bounds(p, size = sizeOf) {
  let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
  for (const [u, c] of p) { const s = size(u); x0 = Math.min(x0, c.x - s.w / 2); x1 = Math.max(x1, c.x + s.w / 2); y0 = Math.min(y0, c.y - s.h / 2); y1 = Math.max(y1, c.y + s.h / 2); }
  return { x0, y0, x1, y1, w: x1 - x0, h: y1 - y0 };
}
const sum = (l, f) => l.reduce((n, x) => n + f(x), 0);
/** Pushes apart the cards that touch; the locked ones stay where they are. */
function spread(p, gap) {
  const ids = [...p.keys()].sort(), fixed = u => !free_(u), size = new Map(ids.map(u => [u, sizeOf(u)]));
  for (let turn = 0; turn < 300; turn++) {
    let any = false;
    for (let n = 0; n < ids.length; n++) for (let m = n + 1; m < ids.length; m++) {
      const [u, v] = [ids[n], ids[m]], a = p.get(u), b = p.get(v), s = size.get(u), t = size.get(v), fu = fixed(u);
      if (fu && fixed(v)) continue;
      const ox = (s.w + t.w) / 2 + gap - Math.abs(a.x - b.x), oy = (s.h + t.h) / 2 + gap - Math.abs(a.y - b.y);
      if (!(ox > 0.5 && oy > 0.5)) continue;
      any = true;
      const k = fu ? 0 : fixed(v) ? 1 : 0.5, axis = ox < oy ? "x" : "y", o = Math.min(ox, oy), way = a[axis] < b[axis] ? -1 : 1;
      a[axis] += way * o * k;
      b[axis] -= way * o * (1 - k);
    }
    if (!any) break;
  }
}
/** Moves the cards there, without two on top of each other. */
async function settleCards(now, gap, show = true) {
  const p = new Map(cards.map(c => [c.uuid, { ...free_(c.uuid) && now.get(c.uuid) || place.get(c.uuid) }]));
  spread(p, gap);
  const steps = [];
  for (const [u, c] of p) {
    if (!free_(u)) continue;
    const x = Math.round(c.x / 10) * 10, y = Math.round(c.y / 10) * 10, old = place.get(u);
    if (x !== old.x || y !== old.y) steps.push(...moved(u, x, y));
  }
  if (steps.length) await change(steps);
  if (show) fit();
}
/** Linked cards attract, all cards repel, everything is pulled to the middle. */
function arrange() {
  const ids = cards.map(c => c.uuid), n = ids.length, near = tree.links.filter(l => place.has(l.from) && place.has(l.to) && l.from !== l.to);
  const cx = sum(ids, u => place.get(u).x) / n, cy = sum(ids, u => place.get(u).y) / n, ideal = 280, steps = n > 300 ? 150 : 500;
  // from a circle in the current order, so that the result does not depend on old overlaps
  const p = new Map(ids.map((u, i) => [u, { x: cx + Math.cos(i / n * 2 * Math.PI) * 140 * Math.sqrt(n), y: cy + Math.sin(i / n * 2 * Math.PI) * 90 * Math.sqrt(n) }]));
  for (let step = 0; step < steps; step++) {
    const f = new Map(ids.map(u => [u, { x: 0, y: 0 }]));
    for (let i = 0; i < n; i++) for (let j = i + 1; j < n; j++) {
      const a = p.get(ids[i]), b = p.get(ids[j]);
      let dx = a.x - b.x, dy = a.y - b.y;
      if (Math.abs(dx) < 0.01 && Math.abs(dy) < 0.01) dx = dy = 1;
      // cards are wide: the distance is measured in a space squashed sideways
      const d = Math.max(10, Math.hypot(dx * 0.62, dy));
      if (d >= ideal * 1.8) continue;
      const r = ideal * ideal / d * (1 - d / (ideal * 1.8)) / d, fa = f.get(ids[i]), fb = f.get(ids[j]);
      fa.x += dx * r; fa.y += dy * r; fb.x -= dx * r; fb.y -= dy * r;
    }
    for (const l of near) {
      const a = p.get(l.from), b = p.get(l.to), dx = b.x - a.x, dy = b.y - a.y, d = Math.max(1, Math.hypot(dx * 0.62, dy)), k = (d - 250) * 0.9 / d, fa = f.get(l.from), fb = f.get(l.to);
      fa.x += dx * k; fa.y += dy * k; fb.x -= dx * k; fb.y -= dy * k;
    }
    const heat = 50 * (1 - step / steps) + 0.5;
    for (const u of ids) {
      const a = p.get(u), v = f.get(u), x = v.x - (a.x - cx) * 0.25, y = v.y - (a.y - cy) * 0.4, m = Math.max(0.001, Math.hypot(x, y)), go = Math.min(m, heat);
      a.x += x / m * go;
      a.y += y / m * go;
    }
  }
  settleCards(p, 38);
}
function lay(kind) {
  const ids = cards.map(c => c.uuid).filter(free_);
  if (!ids.length) return;
  const p = places(kind, ids), a = bounds(ids.map(u => [u, place.get(u)])), b = bounds(p);
  // around the middle the cards had
  for (const c of p.values()) { c.x += (a.x0 + a.x1 - b.x0 - b.x1) / 2; c.y += (a.y0 + a.y1 - b.y0 - b.y1) / 2; }
  settleCards(p, 24);
}
function places(kind, ids) {
  if (kind === "grid") return inGrid(ids);
  if (kind === "rows") return inRows(ids);
  const near = new Map(ids.map(u => [u, []])), seen = new Set(), parts = [], alone = [];
  for (const l of tree.links) if (l.from !== l.to && near.has(l.from) && near.has(l.to)) { near.get(l.from).push(l.to); near.get(l.to).push(l.from); }
  // the cards that hold together, group by group
  for (const u of ids) {
    if (seen.has(u)) continue;
    seen.add(u);
    const g = [u];
    for (const x of g) for (const v of near.get(x)) if (!seen.has(v)) { seen.add(v); g.push(v); }
    if (g.length === 1) alone.push(u); else parts.push(kind === "radial" ? inCircle(g, near) : inTree(g, near, kind === "across"));
  }
  if (alone.length) parts.push(inGrid(alone));
  const out = new Map();
  let at = 0;
  for (const p of parts) {
    const b = bounds(p), stacked = kind === "across";
    for (const [u, c] of p) out.set(u, { x: c.x - b.x0 + (stacked ? 0 : at), y: c.y - b.y0 + (stacked ? at : 0) });
    at += (stacked ? b.h : b.w) + 90;
  }
  return out;
}
function inGrid(ids) {
  const cols = Math.max(1, Math.ceil(Math.sqrt(ids.length))), w = Array(cols).fill(0), h = [];
  // each column and row is as large as its largest card
  ids.forEach((u, i) => { const s = sizeOf(u), c = i % cols, r = Math.floor(i / cols); w[c] = Math.max(w[c], s.w); h[r] = Math.max(h[r] ?? 0, s.h); });
  const before = (l, n) => sum(l.slice(0, n), x => x + 50) + l[n] / 2;
  return new Map(ids.map((u, i) => [u, { x: before(w, i % cols), y: before(h, Math.floor(i / cols)) }]));
}
function inRows(ids) {
  const gap = 24, area = sum(ids, u => (sizeOf(u).w + gap) * (sizeOf(u).h + gap)), wide = Math.max(Math.sqrt(area) * 1.4, ...ids.map(u => sizeOf(u).w)), out = new Map();
  let x = 0, y = 0, tall = 0;
  // cards of the same height together: no holes
  for (const u of [...ids].sort((a, b) => sizeOf(b).h - sizeOf(a).h)) {
    const s = sizeOf(u);
    if (x > 0 && x + s.w > wide) { x = 0; y += tall + gap; tall = 0; }
    out.set(u, { x: x + s.w / 2, y: y + s.h / 2 });
    x += s.w + gap;
    tall = Math.max(tall, s.h);
  }
  return out;
}
/** Each card under the first one that leads to it. */
function forest(roots, near) {
  const kids = new Map(), depth = new Map(roots.map(u => [u, 0])), queue = [...roots];
  for (const a of queue) {
    kids.set(a, []);
    for (const n of near.get(a)) if (!depth.has(n)) { depth.set(n, depth.get(a) + 1); kids.get(a).push(n); queue.push(n); }
  }
  return { kids, depth, deepest: [...queue].reverse() };
}
const hub = (ids, near) => ids.reduce((a, b) => near.get(b).length > near.get(a).length ? b : a);
function inTree(ids, near, across) {
  const reached = new Set(tree.links.filter(l => l.from !== l.to).map(l => l.to));
  let roots = ids.filter(u => !reached.has(u));
  if (!roots.length) roots = [hub(ids, near)];
  const { kids, depth, deepest } = forest(roots, near), wide = u => across ? sizeOf(u).h : sizeOf(u).w, thick = u => across ? sizeOf(u).w : sizeOf(u).h, spans = new Map(), levels = [], out = new Map();
  for (const u of deepest) spans.set(u, Math.max(wide(u) + 40, sum(kids.get(u), k => spans.get(k))));
  for (const u of deepest) levels[depth.get(u)] = Math.max(levels[depth.get(u)] ?? 0, thick(u));
  const put = (u, start) => {
    const n = depth.get(u), b = start + spans.get(u) / 2, t = sum(levels.slice(0, n), x => x + 90) + levels[n] / 2;
    out.set(u, across ? { x: t, y: b } : { x: b, y: t });
    let at = b - sum(kids.get(u), k => spans.get(k)) / 2;
    for (const k of kids.get(u)) { put(k, at); at += spans.get(k); }
  };
  let at = 0;
  for (const u of roots) { put(u, at); at += spans.get(u); }
  return out;
}
function inCircle(ids, near) {
  const root = hub(ids, near), { kids, depth, deepest } = forest([root], near), leaves = new Map(), radius = [0], out = new Map();
  for (const u of deepest) leaves.set(u, Math.max(1, sum(kids.get(u), k => leaves.get(k))));
  // a circle long enough for the cards that stand on it
  for (let n = 1; n <= Math.max(...depth.values()); n++) radius.push(Math.max(radius[n - 1] + 290, sum(ids.filter(u => depth.get(u) === n), u => Math.max(sizeOf(u).w, sizeOf(u).h) + 30) / (2 * Math.PI)));
  const put = (u, a, b) => {
    const t = (a + b) / 2 - Math.PI / 2, r = radius[depth.get(u)];
    out.set(u, { x: Math.cos(t) * r, y: Math.sin(t) * r });
    for (const k of kids.get(u)) { const w = (b - a) * leaves.get(k) / leaves.get(u); put(k, a, a + w); a += w; }
  };
  put(root, 0, 2 * Math.PI);
  return out;
}

// ── The whole graph in small ──
const MAP = { w: 176, h: 112 }, small = $("map").firstElementChild;
let mapped = null;
function drawMap() {
  const on = memory.get("graphMinimap", true) && cards.length > 0;
  $("map").hidden = !on;
  $("mapped").classList.toggle("on", memory.get("graphMinimap", true));
  if (!on || !board.clientWidth) return;
  const v = { x: -pan.x / zoom, y: -pan.y / zoom, w: board.clientWidth / zoom, h: board.clientHeight / zoom }, b = bounds(place, u => cardSize(byId(u), tree));
  const x0 = Math.min(b.x0, v.x), y0 = Math.min(b.y0, v.y), w = Math.max(b.x1, v.x + v.w) - x0, h = Math.max(b.y1, v.y + v.h) - y0;
  const k = Math.min(MAP.w / Math.max(1, w), MAP.h / Math.max(1, h)), ox = (MAP.w - w * k) / 2, oy = (MAP.h - h * k) / 2, dpr = devicePixelRatio || 1;
  mapped = { k, x0, y0, ox, oy };
  if (small.width !== MAP.w * dpr) { small.width = MAP.w * dpr; small.height = MAP.h * dpr; }
  const c = small.getContext("2d");
  c.setTransform(dpr, 0, 0, dpr, 0, 0);
  c.clearRect(0, 0, MAP.w, MAP.h);
  const box = (x, y, w, h, r) => { c.beginPath(); c.roundRect((x - x0) * k + ox, (y - y0) * k + oy, Math.max(2, w * k), Math.max(2, h * k), r); };
  c.globalAlpha = 0.65;
  for (const i of cards) { const p = place.get(i.uuid), s = cardSize(i, tree); c.fillStyle = tint(i); box(p.x - s.w / 2, p.y - s.h / 2, s.w, s.h, 1.5); c.fill(); }
  c.globalAlpha = 1;
  c.beginPath();
  c.roundRect((v.x - x0) * k + ox + 0.75, (v.y - y0) * k + oy + 0.75, Math.max(2, v.w * k - 1.5), Math.max(2, v.h * k - 1.5), 10);
  c.fillStyle = "rgba(255,255,255,.1)";
  c.fill();
  c.strokeStyle = "#f5f6f8";
  c.lineWidth = 1.5;
  c.stroke();
}
small.setAttribute("aria-label", tr("Mini-carte"));
small.setAttribute("role", "img");
small.onpointerdown = small.onpointermove = e => {
  if (e.type === "pointerdown") small.setPointerCapture(e.pointerId);
  if (!mapped || !small.hasPointerCapture(e.pointerId)) return;
  const r = small.getBoundingClientRect();
  look({ x: (e.clientX - r.left - mapped.ox) / mapped.k + mapped.x0, y: (e.clientY - r.top - mapped.oy) / mapped.k + mapped.y0 });
};
function turnMap() {
  memory.set("graphMinimap", !memory.get("graphMinimap", true));
  $("mapped").title = memory.get("graphMinimap", true) ? tr("Cacher la mini-carte") : tr("Afficher la mini-carte");
  drawMap();
}

// ── The bars ──
for (const [t, symbol, help, key] of [["select", "cursorarrow", tr("Sélectionner"), "V"], ["hand", "hand", tr("Déplacer la vue"), "H"], ["arrow", "upright", tr("Relier deux cartes"), "A"], ["pen", "pen", tr("Dessiner"), "P"], ["text", "letter", tr("Écrire un texte"), "T"], ["sticky", "note", tr("Poser un pense-bête"), "N"], ["area", "frame", tr("Tracer un cadre"), "F"]]) {
  const b = tool(symbol, `${help} — ${key}`, () => use(t), 16);
  b.dataset.tool = t;
  $("tools").append(b);
}
/** These three are in the + menu. */
const MORE = [["box", "square", tr("Rectangle"), "R"], ["oval", "oval", tr("Ellipse"), "O"], ["marker", "marker", tr("Surligneur"), "S"]];
const adding = tool("plus", tr("Ajouter au graphe"), () => {
  const r = $("tools").getBoundingClientRect(), m = menu(0, r.bottom + 8, [[["nodes", tr("Nœud personnalisé"), () => editCard(null, "entity")], ["clip", tr("Pièce jointe"), pickAttached], ...MORE.map(([t, symbol, title, key]) => [symbol, title, () => use(t), { key }])]]);
  m.classList.add("narrow");
  m.style.left = r.left + r.width / 2 - m.offsetWidth / 2 + "px";
}, 16);
$("tools").append(el("i", ""), adding);
button("less", "minus", tr("Réduire"), () => setZoom(zoom / 1.2));
button("more", "plus", tr("Agrandir"), () => setZoom(zoom * 1.2));
button("fit", "fit", tr("Tout voir"), fit);
button("mapped", "map", memory.get("graphMinimap", true) ? tr("Cacher la mini-carte") : tr("Afficher la mini-carte"), turnMap);
button("undo", "undo", `${tr("Annuler")} — Ctrl+Z`, () => step("undo"));
button("redo", "redo", `${tr("Rétablir")} — Ctrl+Y`, () => step("redo"));
$("percent").title = tr("Revenir à 100 %");
$("percent").onclick = () => setZoom(1);
use("select");

/** After the project was drawn again: what is around the graph follows. */
function around() {
  for (const b of $("tools").children) if (b.dataset.tool !== "select" && b.dataset.tool !== "hand") b.hidden = !writable;
  if (!writable && using !== "hand" && using !== "select") use("select");
  board.classList.toggle("free", writable);
  followValue();
  drawSide();
  drawFiles();
  drawDates();
  drawPlaces();
  drawClash();
}
function forgetAround() {
  closeMenu();
  closePanel();
  closeQuick();
  closeValue();
  dropWriting();
  closePicker();
  closeFind();
  closeDetails(false);
  use("select");
  copied = null;
  $("toast").hidden = true;
}
/** The keys that change something, or the way of working. True: done with. */
function editing(e) {
  const k = e.key.toLowerCase(), ctrl = e.ctrlKey || e.metaKey, graph = page === "graph";
  if (e.key === "Escape") {
    if (closeMenu() || closePanel() || closePicker() || closeQuick() || closeValue() || stopLinking()) return true;
    if (!graph) { if (!closeDetails()) turn("graph"); return true; }
    if (!$("find").hidden) { closeFind(); return true; }
    if (using !== "select") { use("select"); return true; }
    if (unfocus() || closeDetails()) return true;
    select(null);
    return true;
  }
  if (ctrl && e.altKey) {
    const i = byId(selected);
    if (i && writable && k === "c") { copyStyle(i); return true; }
    if (i && writable && copied && k === "v") { pasteStyle(i); return true; }
    return false;
  }
  if (ctrl && graph && k === "a") { pickAll(); return true; }
  if (!ctrl && !e.altKey && graph) {
    if (k === "0") { fit(); return true; }
    if (k === "n" && (selected || picked.size)) { pickNeighbours(selected ?? [...picked][0]); return true; }
    const t = { v: "select", h: "hand", ...writable && { a: "arrow", p: "pen", t: "text", n: "sticky", f: "area", r: "box", o: "oval", s: "marker" } }[k];
    if (t) { use(t); return true; }
  }
  if (!writable) return false;
  if ((e.key === "Delete" || e.key === "Backspace") && !ctrl) { if (graph) deleteSelected(); else if (chosenFile) toTrash(chosenFile); return true; }
  if (ctrl && k === "z") { step(e.shiftKey ? "redo" : "undo"); return true; }
  if (ctrl && k === "y") { step("redo"); return true; }
  return false;
}
