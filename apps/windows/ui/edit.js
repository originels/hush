// Changing a project: cards, details, arrows. Each change goes to the vault at once and is saved there
// (Session::change, in view/src/lib.rs), then the graph is drawn again from what the vault says.

// ── Saving ──
let writable = false, pending = Promise.resolve(), waiting = 0, head = null, undos = [], redos = [], late = null;

/** A project is on screen: what was done in another one cannot be undone here. */
function begin(d) {
  undos = []; redos = []; late = null; waiting = 0;
  taken(d);
  status(d.writable ? "saved" : "reading");
}
function taken(d) {
  head = d.head;
  writable = d.writable;
  $("steps").hidden = !writable;
  $("undo").disabled = !undos.length;
  $("redo").disabled = !redos.length;
}
function status(s) {
  const e = $("status");
  e.dataset.state = s;
  // seen only when there is something to know, as nothing says it on the Mac when all is well
  e.hidden = s === "saved" || s === "saving";
  e.textContent = { saved: tr("Enregistré"), saving: tr("Enregistrement…"), failed: tr("Non enregistré · Réessayer"), reading: tr("Lecture seule") }[s];
}
$("status").onclick = () => $("status").dataset.state === "failed" ? change([]) : toast(NOT_YOURS);
const NOT_YOURS = tr("Tu peux lire ce projet, pas le modifier : le compte de cet ordinateur n'en a pas le droit.");

/** An account signs every change: it is made before the first one. */
async function signed() {
  if (account) return true;
  if (!await createAccount()) return false;
  if (!current) return true;
  // only now is it known whether this account may write here
  const d = await invoke("project", { inv: current });
  taken(d);
  status(d.writable ? "saved" : "reading");
  if (!d.writable) toast(NOT_YOURS);
  return d.writable;
}
/** Something came from a member: undoing one's own changes would take theirs away. */
function forgetSteps() { undos = []; redos = []; }
/** Does the steps as one version. Gives the new cards, or null when it did not work.
 *  `steps` may be a function, asked once the changes before this one are done. */
async function change(steps, way = "new") {
  const inv = current;
  if (!await signed().catch(e => { toast(wrong(e)); return false; })) { refresh(inv); return null; }
  waiting++;
  status("saving");
  const run = pending.then(async () => {
    let d = null;
    try {
      let before = head;
      d = await invoke("change", { inv, steps: typeof steps === "function" ? steps() : steps });
      if (current !== inv) return null;
      if (d.before !== before) { forgetSteps(); before = d.before; way = d.failed ? "" : "new"; }
      if (d.head !== before) {
        if (way === "new") { undos = [...undos.slice(-99), before]; redos = []; }
        if (way === "undo") { undos.pop(); redos.push(before); }
        if (way === "redo") { redos.pop(); undos.push(before); }
      }
      taken(d);
      if (d.failed) toast(d.failed.code === "moved" ? tr("Un membre vient de modifier ce projet.") : wrong(d.failed));
      return d.failed ? null : d.added;
    } catch (e) {
      if (current === inv) toast(e?.code === "refused" ? NOT_YOURS : wrong(e));
      return null;
    } finally {
      if (current === inv) {
        waiting--;
        if (!d) refresh(inv, "failed");
        else if (!waiting) { settle(d); status(d.unsaved ? "failed" : "saved"); }
      }
    }
  });
  pending = run;
  return run;
}
/** Not while a card is being dragged: it would jump. */
function settle(d) { if (grab) late = d; else paint(d); }
/** Back to what the vault says, after something shown did not go through. */
async function refresh(inv, state) {
  try {
    const d = await invoke("project", { inv });
    if (current !== inv || waiting) return;
    if (d.head !== head) forgetSteps();
    taken(d);
    settle(d);
    readCrew();
    status(!d.writable ? "reading" : await invoke("unsaved") ? "failed" : "saved");
  } catch { if (current === inv && state) status(state); }
}
const step = way => change(() => {
  const to = (way === "undo" ? undos : redos).at(-1);
  return to ? [{ op: "restore", version: to, from: head }] : [];
}, way);

// ── Windows ──
/** A line under the tools, for a moment; one at a time. `stay`: until it is closed, with what closing does. */
let fading;
function toast(text, label, act, stay) {
  const e = $("toast"), gone = () => { e.hidden = true; stay?.(); };
  clearTimeout(fading);
  e.replaceChildren(el("span", "", text), label ? action(label, "", () => { e.hidden = true; act(); }) : "", tool("close", tr("Fermer"), gone, 10));
  e.className = $("project").hidden ? "float low" : "float";
  e.style.setProperty("--shift", $("project").hidden ? "0px" : (lanes().l - lanes().r) / 2 + "px");
  e.hidden = false;
  if (!stay) fading = setTimeout(() => { e.hidden = true; }, label ? 7000 : 5000);
}
const buttons = (...x) => el("div", "row end", ...x);
/** One question. True for yes; Escape is no. */
function ask(title, detail, yes, name = "main") {
  return new Promise(done => {
    const d = sheet("small", v => done(v === "yes"), el("h2", "", title), el("p", "soft", detail), buttons(action(tr("Annuler"), "", () => d.close()), action(yes, name, () => d.close("yes"))));
  });
}
/** A small window with boxes to fill: `send` gets their values and may throw. Gives what it returns, or null. */
function form(title, detail, boxes, yes, send) {
  return new Promise(done => {
    let result = null;
    const inputs = boxes.map(b => {
      const i = el("input");
      Object.assign(i, { type: b.type ?? "text", placeholder: b.label, value: b.value ?? "", required: true, autocomplete: "off", spellcheck: false, maxLength: b.max ?? 200 });
      i.setAttribute("aria-label", b.label);
      return i;
    });
    const ok = el("button", "button main", yes), error = el("p", "wrong"), f = el("form", "", ...inputs, error, buttons(action(tr("Annuler"), "", () => d.close()), ok));
    error.setAttribute("role", "alert");
    f.onsubmit = async e => {
      e.preventDefault();
      if (inputs.some(i => !i.value.trim())) return;
      ok.disabled = true;
      error.textContent = "";
      try { result = await send(inputs.map(i => i.type === "password" ? i.value : i.value.trim())); d.close(); } catch (x) { error.textContent = x instanceof Error ? x.message : wrong(x); } finally { ok.disabled = false; }
    };
    const d = sheet("small", () => { inputs.forEach(i => { i.value = ""; }); done(result); }, el("h2", "", title), el("p", "soft", detail), f);
    inputs[0].focus();
  });
}
const createAccount = () => form(tr("Créer mon compte"), tr("Ton compte reste sur cet ordinateur, à part de tes fichiers. Ni e-mail, ni mot de passe, ni serveur."),
  [{ label: tr("Ton pseudo"), max: 32 }], tr("Créer"), async ([name]) => { account = await invoke("create_account", { name }); return true; });

// ── Menus ──
/** At a point of the window. `groups`: lists of [icon, text, action, { danger, key, off }]; a node is placed as it is.
 *  `about`: what the menu is about, over it, with a grip to move it. */
function menu(x, y, groups, about) {
  closeMenu();
  const m = el("div", "menu float"), list = el("div", "all"), clamp = (v, most) => Math.max(8, Math.min(v, most - 8));
  m.id = "menu";
  m.setAttribute("role", "menu");
  if (about) {
    const grip = el("div", "drag", ...Array.from({ length: 6 }, () => el("i", ""))), title = about[1] && el("strong", "", about[1]);
    if (title) title.dir = "auto";
    m.append(grip, el("div", "over", el("small", "", about[0]), title));
    grip.onpointerdown = e => { grip.setPointerCapture(e.pointerId); grip.from = [e.clientX - m.offsetLeft, e.clientY - m.offsetTop]; };
    grip.onpointermove = e => { if (grip.hasPointerCapture(e.pointerId)) put(e.clientX - grip.from[0], e.clientY - grip.from[1]); };
  }
  for (const g of groups.filter(g => g.length)) {
    list.append(el("div", "group", ...g.map(line => {
      if (line instanceof Node) return line;
      const [symbol, text, act, { danger, key, off } = {}] = line;
      const b = el("button", danger ? "danger" : "", icon(symbol, 14), el("span", "", text), key ? el("kbd", "", key) : "");
      b.setAttribute("role", "menuitem");
      b.disabled = !!off;
      b.onclick = () => { closeMenu(); act(); };
      return b;
    })));
  }
  m.append(list);
  document.body.append(m);
  const put = (x, y) => { m.style.left = clamp(x, innerWidth - m.offsetWidth) + "px"; m.style.top = clamp(y, innerHeight - m.offsetHeight) + "px"; };
  put(x + m.offsetWidth + 8 > innerWidth ? x - m.offsetWidth : x, y);
  m.tabIndex = -1;
  m.focus({ focusVisible: false });
  m.onkeydown = e => {
    const all = [...m.querySelectorAll("button:not(:disabled)")], n = all.indexOf(document.activeElement), d = { ArrowDown: 1, ArrowUp: -1 }[e.key];
    if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); closeMenu(); }
    if (d) { e.preventDefault(); all[n < 0 ? (d > 0 ? 0 : all.length - 1) : (n + d + all.length) % all.length].focus(); }
  };
  return m;
}
function closeMenu() {
  const m = $("menu");
  if (!m) return false;
  const mine = m.contains(document.activeElement);
  m.remove();
  if (mine && !$("project").hidden) board.focus({ focusVisible: false });
  return true;
}
addEventListener("pointerdown", e => { if (!e.target.closest("#menu")) closeMenu(); }, true);
addEventListener("blur", closeMenu);

/** The six colours of a card. The same one again: back to the card's own. */
const swatches = i => paints(i.color, color => change([{ op: "update", item: i.uuid, patch: { color } }]));
function paints(now, take) {
  return el("div", "colors", ...Object.entries({ blue: tr("Bleu"), violet: tr("Violet"), green: tr("Vert"), amber: tr("Ambre"), red: tr("Rouge"), grey: tr("Gris") }).map(([c, name]) => {
    const b = el("button", now === c ? "on" : "");
    b.style.setProperty("--own", COLORS[c]);
    b.title = name;
    b.setAttribute("aria-label", name);
    b.onclick = () => { closeMenu(); take(now === c ? null : c); };
    return b;
  }));
}

// ── Cards ──
async function toTrash(u) {
  const v = byId(u);
  if (!v) return;
  if (selected === u) select(null);
  if (await change([{ op: "delete", item: u }])) toast(tr("Mis à la corbeille : %lld", 1), tr("Annuler"), () => step("undo"));
}
/** A place near the middle of what is seen, where no card is. */
function free(w = 230, h = 130) {
  const c = world_(board.clientWidth / 2, board.clientHeight / 2), boxes = cards.map(k => ({ ...place.get(k.uuid), ...cardSize(k, tree) }));
  // what is drawn over the cards would hide a new one
  for (const m of tree.marks) if (!BEHIND.includes(m.type)) boxes.push({ x: m.x + m.w / 2, y: m.y + m.h / 2, w: m.w, h: m.h });
  const clear = p => boxes.every(b => Math.abs(b.x - p.x) > (b.w + w) / 2 || Math.abs(b.y - p.y) > (b.h + h) / 2);
  for (let r = 0; r < 40; r++) for (let a = 0; a < Math.max(1, r * 6); a++) {
    const t = a / Math.max(1, r * 6) * 2 * Math.PI, p = { x: c.x + Math.cos(t) * r * 90, y: c.y + Math.sin(t) * r * 60 };
    if (clear(p)) return p;
  }
  return c;
}
/** From the window to the graph. */
const world_ = (x, y) => ({ x: (x - pan.x) / zoom, y: (y - pan.y) / zoom });
const pickFiles = async (at, images = false) => addFiles(await invoke("pick_files", { images }), at);
/** Files added on their page stay there until someone puts them on the graph. */
async function keepFiles(paths) {
  if (!paths.length) return;
  const made = await change(paths.map(path => ({ op: "add_file", path, aside: true })));
  if (made?.length) chooseFile(made.at(-1));
}
async function addFiles(paths, at = free()) {
  if (!paths.length) return;
  const made = await change(paths.map((path, n) => ({ op: "add_file", path, x: at.x + n * 24, y: at.y + n * 24 })));
  if (made?.length) select(made.at(-1));
}
/** Where a card goes. A picture laid by an older version becomes a card like the others, as on the Mac. */
function moved(u, x, y) {
  const old = tree.pictures.get(u), out = [];
  if (old) {
    const mark = (type, w, h, more) => ({ id: `${type}-${u}`, type, x: 0, y: 0, w, h, item: u, ...more }), s = tree.sizes.get(u);
    out.push({ op: "board_put", elements: [mark("size", s.w, s.h), mark("flags", 0, 0, { flags: tree.flags.get(u) })] }, { op: "board_remove", ids: old });
  }
  return [...out, { op: "move", item: u, x, y }];
}

// ── A card's window (CardSheet, on the Mac) ──
const MAIN = ["e-mail", "téléphone", "pseudo", "personne", "ip", "domaine", "autre"];
const SINGLE = ["Source", "Lien", "Étiquettes"];
const everyField = [...Object.keys(DATA.fields), ...Object.keys(DATA.brands)];
const byLabel = new Map(everyField.map(k => [plainText(tr(k)), k]));
const shownName = k => { const n = tr(k); return n[0].toUpperCase() + n.slice(1); };
/** What is written in the file: the French name for a known one, as typed otherwise. */
const stored = n => { const b = base(n.trim()); return names.get(b.toLowerCase()) && known(b) ? names.get(b.toLowerCase()) : byLabel.get(plainText(b)) ?? n.trim(); };
const typeLabel = k => k === "autre" ? shownName("autre") : typeName({ kind: "entity", entity_type: k });
const typeIcon = k => k === "autre" ? "doc" : symbol({ kind: "entity", entity_type: k });
const isAddress = v => /^(https?:\/\/|www\.)\S+$/i.test(v) || /^([a-z0-9-]+\.)+[a-z]{2,24}\/\S*$/i.test(v);

/** The types of an entity, by family, with a box to find one. */
function typeMenu(host, under, current, choose) {
  const find = el("input"), list = el("div", "list");
  find.placeholder = tr("Rechercher");
  find.setAttribute("aria-label", tr("Rechercher"));
  const draw = () => {
    const q = plainText(find.value.trim()), line = k => {
      const b = el("button", k === current ? "on" : "", icon(typeIcon(k), 13), el("span", "", k === "autre" ? tr("Personnalisé / autre") : typeLabel(k)), DATA.tickers[k] ? el("small", "soft", DATA.tickers[k]) : "");
      b.type = "button";
      b.title = tr(DATA.about[k]?.[0] || "");
      b.onclick = () => { pop.remove(); choose(k); under.focus(); };
      return b;
    };
    if (!q) return list.replaceChildren(line("autre"), ...DATA.groups.flatMap(([g, l]) => [el("h4", "", tr(g)), ...l.map(line)]));
    const all = DATA.groups.flatMap(([g, l]) => l.map(k => ({ k, name: plainText(typeLabel(k)), more: plainText(tr(g) + " " + tr(DATA.about[k]?.[0] || "")) })));
    const rank = x => x.name.startsWith(q) || plainText(DATA.tickers[x.k] ?? "").startsWith(q) ? 0 : x.name.includes(q) ? 1 : x.more.includes(q) ? 2 : 3;
    const found = all.filter(x => rank(x) < 3).sort((a, b) => rank(a) - rank(b));
    list.replaceChildren(...found.length ? found.map(x => line(x.k)) : [el("p", "soft", tr("Rien trouvé"))]);
  };
  const pop = popup(host, under, find, list);
  find.oninput = draw;
  find.onkeydown = e => { if (e.key === "Enter") { e.preventDefault(); list.querySelector("button")?.click(); } if (e.key === "ArrowDown") { e.preventDefault(); list.querySelector("button")?.focus(); } };
  draw();
  find.focus();
}
/** Under a box of a window, gone at the next click elsewhere. */
function popup(host, under, ...inside) {
  host.querySelector(".popup")?.remove();
  const p = el("div", "popup", ...inside), a = under.getBoundingClientRect(), o = host.getBoundingClientRect();
  host.append(p);
  p.style.left = Math.max(12, Math.min(a.left - o.left, o.width - p.offsetWidth - 12)) + "px";
  p.style.top = Math.max(12, Math.min(a.bottom - o.top + 5, o.height - 262)) + "px";
  p.onkeydown = e => {
    const all = [...p.querySelectorAll("button")], at = all.indexOf(document.activeElement), way = { ArrowDown: 1, ArrowUp: -1 }[e.key];
    if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); p.remove(); under.focus(); }
    else if (way && at >= 0) { e.preventDefault(); all[Math.max(0, Math.min(all.length - 1, at + way))].focus(); }
  };
  return p;
}

/** Details that name someone or something whatever they look like, and those many cards share. */
const SURE = new Set(["Pseudo", "Nom complet", "Numéro d'entreprise", "Plaque", ...Object.keys(DATA.brands)]);
const COMMON = new Set(["Source", "Étiquettes", "Serveurs DNS", "Hébergeur", "Registrar", "Opérateur", "Employeur", "Plateformes"]);
/** Says that what is typed is already on another card, and leads to it (SameCards, on the Mac). It never prevents from adding. */
function sameCards(except, leave, told) {
  const box = el("div", "same"), inv = current;
  box.setAttribute("aria-live", "polite");
  let asked = "[]", wait = 0;
  box.look = values => {
    const now = JSON.stringify(values);
    if (now === asked) return;
    asked = now;
    clearTimeout(wait);
    // not at each letter
    wait = setTimeout(async () => {
      const found = values.length ? await invoke("same", { inv, values, except }).catch(() => []) : [];
      if (now !== asked) return;
      box.here = found.some(s => s.project === inv);
      box.replaceChildren(...found.slice(0, 3).map(s => {
        const inside = s.project === inv, where = [inside ? "" : s.project_title, s.title, s.field ? shownName(names.get(base(s.field).trim().toLowerCase()) ?? base(s.field)) : ""].filter(Boolean).join(" · ");
        const words = el("div", "", el("strong", "", inside ? tr("Déjà dans ce projet") : tr("Aussi dans un autre projet")), el("small", "", where));
        words.lastChild.title = where;
        return el("div", "twin", icon(inside ? "copy" : "folder", 14), words, action(inside ? tr("Voir la carte") : tr("Ouvrir le projet"), "", () => { leave(); showSame(s); }));
      }), found.length > 3 ? el("small", "soft", "+ " + (found.length - 3)) : "");
      told();
    }, values.length ? 250 : 0);
  };
  return box;
}
/** Goes to a card found elsewhere. One that is not on the graph opens instead: looking changes nothing. */
async function showSame(s) {
  if (s.project !== current) await project({ uuid: s.project, title: s.project_title });
  if (s.project !== current) return;
  turn("graph");
  if (place.has(s.item)) go(s.item); else if (byId(s.item)) openDetails(s.item);
}

/** `i`: the card to change; none: a new one of this kind, at this place, reached from `from`. */
function editCard(i, kind = i?.kind, at = null, from = null, asking = null, first = "autre") {
  if (!i && !at) at = free();
  let type = i?.entity_type ?? first, drafts = [], n = 0;
  const draft = (name, value, key) => ({ id: ++n, name, value, key });
  const facts = i?.fields ?? [];
  drafts = facts.map(f => draft(known(f.name) ? tr(names.get(base(f.name).trim().toLowerCase()) ?? base(f.name)) : base(f.name), f.value, f.name));
  if (i && kind !== "link" && i.url) drafts.splice(Math.min(i.url_at ?? drafts.length, drafts.length), 0, draft(tr("Lien"), i.url));
  if (i?.source) drafts.push(draft(tr("Source"), i.source));
  if (i?.tags?.length) drafts.push(draft(tr("Étiquettes"), i.tags.join(", ")));

  const box = (label, value, area) => {
    const e = el(area ? "textarea" : "input");
    e.value = value;
    e.dir = "auto";
    e.autocomplete = "off";
    e.spellcheck = !!area;
    e.setAttribute("aria-label", label);
    return e;
  };
  const part = (title, ...x) => el("section", "", el("h3", "", title), ...x);
  const heading = i ? tr("Modifier la carte") : { entity: tr("Nouvelle entité"), text: tr("Nouvelle note"), link: tr("Nouveau lien"), folder: tr("Nouveau dossier") }[kind];
  const titleName = kind === "entity" && !i ? tr("Qu'est-ce que tu ajoutes ?") : tr("Titre");
  const title = box(titleName, i?.title ?? ""), address = box(tr("Adresse"), kind === "link" ? i?.url ?? "" : ""), text = box(tr("Description (facultative)"), i?.text ?? "", true);
  address.placeholder = "https://…";
  if (kind !== "text") text.placeholder = tr("Une courte note, par exemple comment tu le sais");
  let following = null, placing = null;
  const journey = el("section", "journey"), grid = el("div", "types"), lines = el("div", "drafts"), chips = el("div", "chips"), dates = el("div", "reading");
  dates.setAttribute("role", "status");
  const save = el("button", "button main", i ? tr("Enregistrer") : kind === "entity" ? tr("Ajouter l'entité") : tr("Ajouter"));

  // ── already on another card? ──
  const twinTitle = sameCards(i?.uuid ?? null, () => d.close(), taken), twinDetail = sameCards(i?.uuid ?? null, () => d.close(), taken);
  function taken() { if (!i) save.textContent = twinTitle.here || twinDetail.here ? tr("Ajouter quand même") : kind === "entity" ? tr("Ajouter l'entité") : tr("Ajouter"); }
  function lookAround() {
    const main = [], had = new Set([...facts.map(f => f.value), i?.url]);
    // the title of an entity says what it is; a note may well have the title of another
    if (kind === "entity" && title.value.trim() !== i?.title) main.push(title.value);
    if (kind === "link" && address.value.trim() !== i?.url) main.push(address.value);
    twinTitle.look(main.map(v => v.trim()).filter(Boolean).map(value => ({ value, sure: true })));
    twinDetail.look(drafts.map(x => ({ value: x.value.trim(), name: base(stored(x.name)) })).filter(x => x.value && !had.has(x.value) && !COMMON.has(x.name)).map(x => ({ value: x.value, sure: SURE.has(x.name) })));
  }

  /** Under the details: what the timeline understands of their dates, and how to write one. */
  let asked = 0;
  async function readThem() {
    const n = ++asked, all = drafts.filter(x => x.name.trim() && !(trip() && stored(x.name) !== "Date" && TRIP_FIELDS.includes(stored(x.name)))), list = all.length ? await invoke("read_dates", { dates: all.map(x => ({ name: stored(x.name), value: x.value.trim() })), how: asWritten }).catch(() => []) : [];
    if (n !== asked) return;
    const read = all.map((x, k) => [x, list[k]]).filter(([, r]) => r);
    dates.replaceChildren(...read.filter(([x]) => x.value.trim()).map(([x, r]) => el("p", r.year == null ? "unclear" : "", icon("calendar", 12), el("span", "", r.year == null ? `\u2068${x.value.trim()}\u2069 · ${tr("date pas comprise")}` : `${x.name.trim()} · ${understood(r)}`))),
      read.some(([, r]) => r.year == null) ? el("p", "", tr("Tu peux écrire « 15 juin 2021, 14:30 », « 2019 – 2021 », « depuis 2019 » ou « vers 2019 ».")) : "");
  }

  function drawTypes() {
    if (kind !== "entity") return;
    title.placeholder = i ? "" : tr(DATA.about[type]?.[1] || "@…");
    const picked = !MAIN.some(t => t === type.toLowerCase());
    const more = el("button", picked ? "on" : "", picked ? icon(typeIcon(type), 13) : "", el("span", "", picked ? typeLabel(type) : tr("Plus de types")), icon("down", 11));
    more.type = "button";
    more.onclick = () => typeMenu(d, more, type, choose);
    grid.replaceChildren(...MAIN.map(t => {
      const b = el("button", t === type.toLowerCase() ? "on" : "", icon(typeIcon(t), 13), el("span", "", typeLabel(t)));
      b.type = "button";
      b.setAttribute("aria-pressed", t === type.toLowerCase());
      b.onclick = () => choose(t);
      return b;
    }), more);
  }
  /** A new type brings its own details: the lines left empty under the old one go. */
  function choose(t) {
    type = t;
    const fits = suggestions();
    drafts = drafts.filter(d => d.value.trim() || !d.name.trim() || fits.includes(stored(d.name)));
    drawTypes();
    drawLines();
  }
  const trip = () => kind === "entity" && isTrip(type);
  const suggestions = () => {
    if (trip()) return tripDetails(wayOf(drafts.map(x => ({ name: stored(x.name), value: x.value }))));
    if (kind !== "entity") return ["Source", "Étiquettes", "Auteur", "Date", "Lieu"];
    const t = type.toLowerCase();
    return DATA.suggest[DATA.wallets.some(k => k.toLowerCase() === t) ? "crypto" : brands.has(t) ? "compte" : t] ?? DATA.suggest[""];
  };
  const fixed = x => ["Source", "Étiquettes"].includes(stored(x.name));
  const written_ = () => drafts.filter(x => x.value.trim()).map(x => ({ name: stored(x.name), value: x.value.trim() }));
  /** The form of a trip: how, from where, to where, when, with its map that follows. Its lines are not among the others. */
  function drawTrip() {
    journey.hidden = !trip();
    if (!trip()) return void journey.replaceChildren();
    const get = n => drafts.find(x => stored(x.name) === n)?.value ?? "", set = (n, v) => {
      const x = drafts.find(x => stored(x.name) === n);
      if (x) x.value = v; else if (v) drafts.unshift(draft(shownName(n), v));
      lookAround();
    };
    const map = el("div", "going_"), input = (n, hint) => {
      const b = box(shownName(n), get(n));
      b.placeholder = hint;
      b.oninput = () => { set(n, b.value); follow(); };
      b.onchange = () => drawLines();
      return el("label", "", el("span", "", shownName(n)), b);
    };
    const now = wayOf(written_()), [a, b] = WAYS[now][2];
    const chosen = el("div", "rides", ...Object.entries(WAYS).map(([w, [symbol, say]]) => { const b = el("button", w === now ? "on" : "", icon(symbol, 15), say()); b.type = "button"; b.setAttribute("aria-pressed", w === now); b.onclick = () => { set("Transport", w); drawLines(); }; return b; }));
    const back = tool("swap", tr("Inverser le départ et l'arrivée"), () => { const [c, d, e, f] = [get("Départ"), get("Arrivée"), get(a), get(b)]; set("Départ", d); set("Arrivée", c); set(a, f); set(b, e); drawLines(); }, 14);
    let asked = "";
    function follow() {
      const list = written_(), of = n => list.find(f => f.name === n)?.value ?? "", from = of("Départ"), to = of("Arrivée"), way = wayOf(list), k = JSON.stringify([from, to, of("Étapes"), way, of("Date"), of("Heure de départ"), of("Heure d'arrivée")]);
      if (!from || !to) { asked = ""; return map.replaceChildren(); }
      const s = sightsIn({ kind: "trajet", title: "", fields: ["Départ", "Arrivée", "Étapes"].map(name => ({ name, value: of(name) })) });
      if (!s || k === asked) return;
      asked = k;
      const lost = (s[0]?.stops ?? []).filter(p => p.lat == null), t = tripOf(list, s[0]);
      if (!s[0] || lost.length) return map.replaceChildren(...lost.length ? [el("p", "amber", tr("Lieu inconnu : %@", lost.map(p => p.value).join(", ")))] : []);
      map.replaceChildren(sightPicture(s[0], 526, 190, way), t.lasts ? el("p", "", [tr("Durée"), t.lasts, tr("chaque heure est celle du lieu")].join(" · ")) : "");
    }
    sightsCame.delete(following);
    sightsCame.add(following = follow);
    journey.replaceChildren(chosen, el("div", "ends", input("Départ", tr("Paris")), back, input("Arrivée", tr("Tokyo"))), el("div", "ends", input("Date", "12/03/2026"), input("Heure de départ", "14:30"), input("Heure d'arrivée", "09:15 +1")), input("Étapes", tr("Une escale, ou plusieurs séparées par des virgules")), map);
    follow();
  }
  /** The map of the place that is being written, under its line. */
  function picture_(x, row) {
    row.querySelector(".placed")?.remove();
    if (kind !== "entity" || trip() || !x.value.trim() || document.activeElement !== row.lastInput) return;
    const name = stored(x.name), s = sightsIn({ kind: type, title: "", fields: [{ name, value: x.value.trim() }, ...drafts.filter(o => o !== x && o.value.trim()).map(o => ({ name: stored(o.name), value: o.value.trim() }))] })?.find(s => s.field === name);
    if (!s || !canShow(s)) return;
    const title = el("strong", "", s.title);
    title.dir = "auto";
    row.append(el("div", "placed", sightPicture(s, 200, 118), title));
  }
  function drawLines(focus, which = 1) {
    if (trip()) drafts.sort((a, b) => TRIP_FIELDS.includes(stored(b.name)) - TRIP_FIELDS.includes(stored(a.name)));
    drawTrip();
    const twins = x => drafts.filter(o => stored(o.name).toLowerCase() === stored(x.name).toLowerCase());
    lines.replaceChildren(...drafts.map(x => {
      const name = box(tr("Nom du champ"), x.name), value = box(tr("Valeur"), x.value), pic = el("span", "pic"), number = el("small", "");
      name.placeholder = tr("Nom du champ");
      value.placeholder = tr("Valeur");
      let late = 0;
      const soon_ = () => { clearTimeout(late); late = setTimeout(() => { sightsCame.delete(placing); sightsCame.add(placing = () => picture_(x, row)); picture_(x, row); }, 250); };
      const show = () => {
        const all = twins(x);
        pic.replaceChildren(x.name.trim() ? icon(fieldIcon(stored(x.name), x.value), 12) : "");
        number.textContent = x.name.trim() && all.length > 1 && !SINGLE.includes(stored(x.name)) ? "#" + (all.indexOf(x) + 1) : "";
      };
      const suggest = () => {
        const q = plainText(name.value.trim()), used = drafts.filter(o => o !== x).map(o => stored(o.name)).filter(o => SINGLE.includes(o));
        if (kind === "link") used.push("Lien");
        const pool = everyField.filter(k => !used.includes(k)).map(k => [k, plainText(tr(k))]);
        const first = ([k, l]) => l.startsWith(q) || plainText(DATA.tickers[k] ?? "").startsWith(q);
        const found = q ? [...pool.filter(first), ...pool.filter(x => !first(x) && x[1].includes(q))] : pool;
        d.querySelector(".popup")?.remove();
        // nothing to suggest once the name is exactly a known one
        if (!found.length || found.length === 1 && found[0][1] === q) return;
        popup(d, name, el("div", "list", ...found.slice(0, 40).map(([k]) => {
          const b = el("button", "", icon(known(k), 12), el("span", "", shownName(k)));
          b.type = "button";
          // before the box loses the keyboard, which closes the list
          b.onpointerdown = e => e.preventDefault();
          b.onclick = () => { x.name = name.value = shownName(k); d.querySelector(".popup")?.remove(); show(); value.focus(); };
          return b;
        })));
      };
      name.oninput = () => { x.name = name.value; name.classList.remove("missing"); show(); suggest(); };
      name.onfocus = () => { if (!name.value.trim()) suggest(); };
      name.onblur = e => { if (!e.relatedTarget?.closest?.(".popup")) d.querySelector(".popup")?.remove(); };
      name.onkeydown = e => {
        const first = d.querySelector(".popup button");
        if (first && e.key === "Enter") { e.preventDefault(); first.click(); }
        if (first && e.key === "ArrowDown") { e.preventDefault(); first.focus(); }
        if (first && e.key === "Escape") { e.preventDefault(); e.stopPropagation(); d.querySelector(".popup").remove(); }
      };
      value.oninput = () => { x.value = value.value; show(); soon_(); };
      value.onfocus = soon_;
      value.onblur = () => row.querySelector(".placed")?.remove();
      const grip = el("span", "grip", icon("list", 11)), out = action("", "bare", () => { drafts = drafts.filter(o => o !== x); drawLines(); lookAround(); });
      out.append(icon("close", 12));
      out.title = tr("Retirer");
      out.setAttribute("aria-label", tr("Retirer"));
      grip.title = tr("Glisser pour changer l'ordre");
      const row = el("div", "draft", grip, el("label", "name", pic, name, number), value, out);
      if (fixed(x)) grip.style.visibility = "hidden";
      row.lastInput = value;
      row.hidden = trip() && TRIP_FIELDS.includes(stored(x.name));
      grip.onpointerdown = e => { e.preventDefault(); grip.setPointerCapture(e.pointerId); row.classList.add("dragged"); };
      grip.onpointermove = e => {
        if (!grip.hasPointerCapture(e.pointerId)) return;
        // the line goes where the pointer is, above the source and the tags
        const list = [...lines.children], hidden = list.filter(r => r.hidden).length, last = drafts.filter(o => !fixed(o)).length - 1, from = list.indexOf(row);
        const to = Math.max(hidden, Math.min(last, hidden + Math.floor((e.clientY - lines.getBoundingClientRect().top) / (lines.offsetHeight / (list.length - hidden)))));
        if (to === from) return;
        drafts.splice(to, 0, ...drafts.splice(from, 1));
        // the others move: taking the line itself off the page would let the pointer go
        if (to > from) for (const o of list.slice(from + 1, to + 1)) row.before(o); else for (const o of list.slice(to, from).reverse()) row.after(o);
      };
      grip.onlostpointercapture = () => { row.classList.remove("dragged"); drawLines(); };
      show();
      if (x === focus) queueMicrotask(() => (which ? value : name).focus());
      return row;
    }));
    readThem();
    const open = drafts.map(x => stored(x.name));
    chips.replaceChildren(...suggestions().filter(k => !SINGLE.includes(k) || !open.includes(k)).map(k => {
      const logo = known(k)?.startsWith("logo:"), b = action("", "chip", () => add(k));
      b.append(icon(logo ? known(k) : "plus", 11), shownName(k));
      return b;
    }), action(tr("Autre champ…"), "chip other", () => add("")));
  }
  function add(k) {
    const empty = k && drafts.find(x => stored(x.name) === k && !x.value.trim());
    const blank = drafts.find(x => !x.name.trim() && !x.value.trim());
    let x = empty || blank;
    if (x) { if (!empty) x.name = k && shownName(k); } else {
      x = draft(k && shownName(k), "");
      drafts.splice(fixed(x) ? drafts.length : drafts.findLastIndex(o => !fixed(o)) + 1, 0, x);
    }
    drawLines(x, k ? 1 : 0);
  }
  /** What the lines say, as the file keeps it (DetailValues, on the Mac). None: a value has no name. */
  function values() {
    const out = { source: null, url: null, at: null, tags: [], fields: [] };
    const kept = x => x.key && base(x.key).toLowerCase() === base(stored(x.name)).toLowerCase() ? x.key : null;
    // what was there keeps its name, and with it its look on the graph and its history
    const taken = new Set(drafts.filter(x => x.value.trim() && kept(x)).map(x => kept(x).toLowerCase()));
    const used = new Set(drafts.map(x => stored(x.name)));
    for (const x of drafts) {
      const value = x.value.trim();
      if (!value) continue;
      let name = stored(x.name);
      if (!name && isAddress(value)) {
        name = ["Site web", "Lien du profil", ...kind === "link" ? [] : ["Lien"]].find(k => !used.has(k)) ?? "Site web";
        used.add(name);
      }
      if (!name) { const e = lines.children[drafts.indexOf(x)].querySelector("input"); e.classList.add("missing"); e.focus(); return null; }
      if (name === "Source") out.source = value;
      else if (name === "Lien" && kind !== "link") { out.url = value; out.at = out.fields.length; } else if (name === "Étiquettes") out.tags.push(...value.split(",").map(t => t.trim()).filter(Boolean));
      else {
        let own = kept(x);
        if (!own) for (own = name, n = 2; taken.has(own.toLowerCase()); n++) own = `${base(name)} #${n}`;
        taken.add(own.toLowerCase());
        out.fields.push({ name: own, value });
      }
    }
    if (out.at === out.fields.length) out.at = null;
    return out;
  }
  async function send(e) {
    e.preventDefault();
    let name = title.value.trim();
    const where = address.value.trim();
    if (kind === "link" && !name) name = where;
    // a trip is named after its two ends, unless one writes something else
    if (trip() && !name) { const [a, b] = ["Départ", "Arrivée"].map(n => written_().find(f => f.name === n)?.value); if (a && b) name = `${a} → ${b}`; }
    if (!name) return title.focus();
    if (kind === "link" && !where && !i) return address.focus();
    const v = values();
    if (!v) return;
    const words = text.value.trim() ? text.value : null, url = kind === "link" ? where || null : v.url;
    d.close();
    // the timeline shows the date that was just added
    if (datesBefore) datesBefore.sent = true;
    if (!i) {
      const patch = { title: name, text: words, url, url_at: v.at, source: v.source, tags: v.tags, fields: v.fields, ...kind === "entity" ? { entity_type: type } : {} };
      const made = await change([{ op: "add", kind, x: at.x, y: at.y, from, patch }]);
      if (made?.length) select(made[0]);
      return;
    }
    // only what was changed here
    const p = {}, differs = (a, b) => JSON.stringify(a) !== JSON.stringify(b);
    if (name !== i.title) p.title = name;
    if (kind === "entity" && type !== (i.entity_type ?? "autre")) p.entity_type = type;
    if ((words ?? "") !== (i.text ?? "")) p.text = words;
    if ((v.source ?? "") !== (i.source ?? "")) p.source = v.source;
    if ((url ?? "") !== (i.url ?? "")) p.url = url;
    if (differs(v.tags, i.tags ?? [])) p.tags = v.tags;
    if (differs(v.fields, facts.map(f => ({ name: f.name, value: f.value }))) || v.at !== (i.url_at ?? null)) { p.fields = v.fields; p.url_at = v.at; }
    if (Object.keys(p).length) change([{ op: "update", item: i.uuid, patch: p }]);
  }

  // its picture is changed at once, not with « Enregistrer »
  const pictured_ = el("section", ""), drawPhoto = () => { const now = i && byId(i.uuid); if (now) pictured_.replaceChildren(photoButton(now, drawPhoto)); };
  drawPhoto();
  const close = closer(() => d.close()), older = action("", "", () => {
    const shown_ = f.querySelector(".past");
    if (shown_) shown_.remove(); else f.querySelector(".middle").append(cardPast(i));
    sayOlder(!shown_);
  });
  const sayOlder = on => { const t = on ? tr("Masquer son historique") : tr("Voir son historique"); older.title = t; older.setAttribute("aria-label", t); older.setAttribute("aria-pressed", on); older.classList.toggle("on", on); };
  older.append(icon("clock", 14));
  sayOlder(false);
  const f = el("form", "", el("header", "", el("div", "", el("h2", "", heading), el("p", "soft", i ? tr("Change ce que tu veux, puis enregistre.") : kind === "entity" ? tr("Seule la première case est obligatoire. Tu pourras tout changer ensuite.") : "")), close),
    el("div", "middle",
      i && !i.file && kind !== "folder" ? pictured_ : "",
      kind === "link" ? part(tr("Adresse"), address, twinTitle) : "",
      part(titleName, title, kind === "link" ? "" : twinTitle),
      i?.file ? el("p", "soft code", `${i.file.name} · ${size(i.file.size)}`) : "",
      kind === "entity" ? part(tr("Type"), grid) : "",
      journey,
      kind === "text" ? part(tr("Texte"), text) : "",
      part(tr("Détails (facultatif)"), lines, dates, twinDetail, chips),
      ["text", "folder"].includes(kind) ? "" : part(tr("Description (facultative)"), text)),
    el("footer", "", i ? remove(() => { d.close(); toTrash(i.uuid); }, tr("Mettre à la corbeille")) : "", i ? older : "", el("span", "gap"), action(tr("Annuler"), "", () => d.close()), save));
  f.onsubmit = send;
  // after the box typed in has told its line
  f.addEventListener("input", lookAround);
  lines.addEventListener("input", readThem);
  drawTypes();
  drawLines();
  const d = sheet("card-sheet", () => { sightsCame.delete(following); sightsCame.delete(placing); board.focus(); }, f);
  d.addEventListener("pointerdown", e => { if (!e.target.closest(".popup")) d.querySelector(".popup")?.remove(); });
  // changing a card: nothing is selected, one key must not erase the title
  if (!i) (kind === "link" ? address : title).focus(); else { title.focus(); title.setSelectionRange(title.value.length, title.value.length); }
  if (asking) add(asking);
  // a new card is named first: its line is there, ready
  if (asking && !i) queueMicrotask(() => title.focus());
}
function remove(act, help) {
  const b = action("", "danger", act);
  b.append(icon("trash", 14));
  b.title = help;
  b.setAttribute("aria-label", help);
  return b;
}
