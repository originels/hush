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
  $("tools").hidden = !writable;
  $("undo").disabled = !undos.length;
  $("redo").disabled = !redos.length;
}
function status(s) {
  const e = $("status");
  e.dataset.state = s;
  e.textContent = { saved: tr("Enregistré"), saving: tr("Enregistrement…"), failed: tr("Non enregistré · Réessayer"), reading: tr("Lecture seule") }[s];
  e.disabled = s === "saved" || s === "saving";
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
      const before = head;
      d = await invoke("change", { inv, steps: typeof steps === "function" ? steps() : steps });
      if (current !== inv) return null;
      if (d.head !== before) {
        if (way === "new") { undos = [...undos.slice(-99), before]; redos = []; }
        if (way === "undo") { undos.pop(); redos.push(before); }
        if (way === "redo") { redos.pop(); undos.push(before); }
      }
      taken(d);
      if (d.failed) toast(wrong(d.failed));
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
    taken(d);
    settle(d);
    status(!d.writable ? "reading" : await invoke("unsaved") ? "failed" : "saved");
  } catch { if (current === inv && state) status(state); }
}
const step = way => change(() => {
  const to = (way === "undo" ? undos : redos).at(-1);
  return to ? [{ op: "restore", version: to }] : [];
}, way);

// ── Windows ──
/** Shows for a moment; one at a time. */
let fading;
function toast(text, label, act) {
  const e = $("toast");
  clearTimeout(fading);
  e.replaceChildren(el("span", "", text), label ? action(label, "", () => { e.hidden = true; act(); }) : "");
  e.hidden = false;
  fading = setTimeout(() => { e.hidden = true; }, label ? 7000 : 5000);
}
const buttons = (...x) => el("div", "row end", ...x);
/** One question. True for yes; Escape is no. */
function ask(title, detail, yes) {
  return new Promise(done => {
    const d = sheet("small", v => done(v === "yes"), el("h2", "", title), el("p", "soft", detail), buttons(action(tr("Annuler"), "", () => d.close()), action(yes, "main", () => d.close("yes"))));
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

$("new").onclick = async () => {
  if (busy) return;
  try {
    account ??= await invoke("account");
    if (!account && !await createAccount()) return;
  } catch (e) { $("wrong").textContent = wrong(e); return; }
  const v = await form(tr("Nouveau coffre"), tr("Un fichier chiffré qui garde tous tes projets. Personne ne peut retrouver un mot de passe oublié."),
    [{ label: tr("Nom du coffre"), value: tr("Mes projets"), max: 80 }, { label: tr("Mot de passe"), type: "password" }, { label: tr("Encore une fois"), type: "password" }], tr("Choisir où le garder…"),
    async ([name, password, again]) => {
      if (password !== again) throw new Error(tr("Les deux mots de passe sont différents."));
      const path = await invoke("place", { name: name.replace(/[\\/:*?"<>|]/g, " ").trim() || "Hush" });
      return path && await invoke("create", { path, name, password });
    });
  if (v) { $("wrong").textContent = ""; home(v); }
};
$("add-project").append(icon("plus", 14), tr("Nouveau projet"));
$("add-project").onclick = async () => {
  if (!await signed().catch(e => { $("about").textContent = wrong(e); return false; })) return;
  const title = tr("Nouveau projet");
  const made = await form(title, tr("Un projet rassemble tout ce que tu trouves sur un sujet : notes, liens, fichiers, entités, et les flèches qui les relient."),
    [{ label: tr("Titre du projet"), max: 120 }], tr("Créer"), async ([title]) => ({ title, uuid: await invoke("create_project", { title }) }));
  if (made) project(made);
};

// ── Menus ──
/** At a point of the window. `groups`: lists of [icon, text, action, danger]; a node is placed as it is. */
function menu(x, y, groups) {
  closeMenu();
  const m = el("div", "menu float");
  m.id = "menu";
  m.setAttribute("role", "menu");
  for (const g of groups.filter(g => g.length)) {
    m.append(el("div", "group", ...g.map(line => {
      if (line instanceof Node) return line;
      const b = el("button", line[3] ? "danger" : "", icon(line[0], 14), el("span", "", line[1]));
      b.setAttribute("role", "menuitem");
      b.onclick = () => { closeMenu(); line[2](); };
      return b;
    })));
  }
  $("project").append(m);
  m.style.left = Math.max(8, Math.min(x, innerWidth - m.offsetWidth - 8)) + "px";
  m.style.top = Math.max(8, Math.min(y, innerHeight - m.offsetHeight - 8)) + "px";
  m.querySelector("button")?.focus({ focusVisible: false });
  m.onkeydown = e => {
    const all = [...m.querySelectorAll("button")], n = all.indexOf(document.activeElement), d = { ArrowDown: 1, ArrowUp: -1 }[e.key];
    if (d) { e.preventDefault(); all[(n + d + all.length) % all.length].focus(); }
  };
}
function closeMenu() {
  const m = $("menu");
  if (!m) return false;
  m.remove();
  return true;
}
addEventListener("pointerdown", e => { if (!e.target.closest("#menu")) closeMenu(); }, true);
addEventListener("blur", closeMenu);

const kinds = (at, from) => [
  ["nodes", tr("Entité"), () => editCard(null, "entity", at, from)],
  ["text", tr("Note"), () => editCard(null, "text", at, from)],
  ["link", tr("Lien"), () => editCard(null, "link", at, from)],
  ["folder", tr("Dossier"), () => editCard(null, "folder", at, from)],
  ...from ? [] : [["doc", tr("Ajouter des fichiers"), () => addFiles(at)]],
];
function cardMenu(i, x, y) {
  const colors = el("div", "colors", ...Object.entries({ blue: tr("Bleu"), violet: tr("Violet"), green: tr("Vert"), amber: tr("Ambre"), red: tr("Rouge"), grey: tr("Gris") }).map(([c, name]) => {
    const b = el("button", i.color === c ? "on" : "");
    b.style.setProperty("--own", COLORS[c]);
    b.title = name;
    b.setAttribute("aria-label", name);
    // the same one again: back to the card's own colour
    b.onclick = () => { closeMenu(); change([{ op: "update", item: i.uuid, patch: { color: i.color === c ? null : c } }]); };
    return b;
  }));
  menu(x, y, [[["pencil", tr("Modifier"), () => editCard(i)], ["swap", tr("Relier la carte"), () => connect(i.uuid)]], [colors], [["trash", tr("Mettre à la corbeille"), () => toTrash(i.uuid), true]]]);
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
  const clear = p => boxes.every(b => Math.abs(b.x - p.x) > (b.w + w) / 2 || Math.abs(b.y - p.y) > (b.h + h) / 2);
  for (let r = 0; r < 40; r++) for (let a = 0; a < Math.max(1, r * 6); a++) {
    const t = a / Math.max(1, r * 6) * 2 * Math.PI, p = { x: c.x + Math.cos(t) * r * 90, y: c.y + Math.sin(t) * r * 60 };
    if (clear(p)) return p;
  }
  return c;
}
/** From the window to the graph. */
const world_ = (x, y) => ({ x: (x - pan.x) / zoom, y: (y - pan.y) / zoom });
async function addFiles(at = free()) {
  const paths = await invoke("pick_files");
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

/** `i`: the card to change; none: a new one of this kind, at this place, reached from `from`. */
function editCard(i, kind = i?.kind, at = null, from = null) {
  if (!i && !at) at = free();
  let type = i?.entity_type ?? "autre", drafts = [], n = 0;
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
  const grid = el("div", "types"), lines = el("div", "drafts"), chips = el("div", "chips");
  const save = el("button", "button main", i ? tr("Enregistrer") : kind === "entity" ? tr("Ajouter l'entité") : tr("Ajouter"));

  function drawTypes() {
    if (kind !== "entity") return;
    title.placeholder = i ? "" : tr(DATA.about[type]?.[1] || "@…");
    const picked = !MAIN.some(t => t === type.toLowerCase());
    const more = el("button", picked ? "on" : "", picked ? icon(typeIcon(type), 13) : "", el("span", "", picked ? typeLabel(type) : tr("Plus de types")), icon("down", 11));
    more.type = "button";
    more.onclick = () => typeMenu(more);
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
  const suggestions = () => {
    if (kind !== "entity") return ["Source", "Étiquettes", "Auteur", "Date", "Lieu"];
    const t = type.toLowerCase();
    return DATA.suggest[brands.has(t) ? "compte" : t] ?? DATA.suggest[""];
  };
  function typeMenu(under) {
    const find = box(tr("Rechercher"), ""), list = el("div", "list");
    find.placeholder = tr("Rechercher");
    const draw = () => {
      const q = plainText(find.value.trim()), line = k => {
        const b = el("button", k === type ? "on" : "", icon(typeIcon(k), 13), el("span", "", k === "autre" ? tr("Personnalisé / autre") : typeLabel(k)));
        b.type = "button";
        b.title = tr(DATA.about[k]?.[0] || "");
        b.onclick = () => { pop.remove(); choose(k); under.focus(); };
        return b;
      };
      if (!q) return list.replaceChildren(line("autre"), ...DATA.groups.flatMap(([g, l]) => [el("h4", "", tr(g)), ...l.map(line)]));
      const all = DATA.groups.flatMap(([g, l]) => l.map(k => ({ k, name: plainText(typeLabel(k)), more: plainText(tr(g) + " " + tr(DATA.about[k]?.[0] || "")) })));
      const rank = x => x.name.startsWith(q) ? 0 : x.name.includes(q) ? 1 : x.more.includes(q) ? 2 : 3;
      const found = all.filter(x => rank(x) < 3).sort((a, b) => rank(a) - rank(b));
      list.replaceChildren(...found.length ? found.map(x => line(x.k)) : [el("p", "soft", tr("Rien trouvé"))]);
    };
    const pop = popup(under, find, list);
    find.oninput = draw;
    find.onkeydown = e => { if (e.key === "Enter") { e.preventDefault(); list.querySelector("button")?.click(); } if (e.key === "ArrowDown") { e.preventDefault(); list.querySelector("button")?.focus(); } };
    draw();
    find.focus();
  }
  /** Under a box of this window, gone at the next click elsewhere. */
  function popup(under, ...inside) {
    d.querySelector(".popup")?.remove();
    const p = el("div", "popup", ...inside), a = under.getBoundingClientRect(), o = d.getBoundingClientRect();
    d.append(p);
    p.style.left = Math.max(12, Math.min(a.left - o.left, o.width - p.offsetWidth - 12)) + "px";
    p.style.top = Math.max(12, Math.min(a.bottom - o.top + 5, o.height - 262)) + "px";
    p.onkeydown = e => {
      const all = [...p.querySelectorAll("button")], at = all.indexOf(document.activeElement), way = { ArrowDown: 1, ArrowUp: -1 }[e.key];
      if (e.key === "Escape") { e.preventDefault(); e.stopPropagation(); p.remove(); under.focus(); }
      else if (way && at >= 0) { e.preventDefault(); all[Math.max(0, Math.min(all.length - 1, at + way))].focus(); }
    };
    return p;
  }

  const fixed = x => ["Source", "Étiquettes"].includes(stored(x.name));
  function drawLines(focus, which = 1) {
    const twins = x => drafts.filter(o => stored(o.name).toLowerCase() === stored(x.name).toLowerCase());
    lines.replaceChildren(...drafts.map(x => {
      const name = box(tr("Nom du champ"), x.name), value = box(tr("Valeur"), x.value), pic = el("span", "pic"), number = el("small", "");
      name.placeholder = tr("Nom du champ");
      value.placeholder = tr("Valeur");
      const show = () => {
        const all = twins(x);
        pic.replaceChildren(x.name.trim() ? icon(fieldIcon(stored(x.name), x.value), 12) : "");
        number.textContent = x.name.trim() && all.length > 1 && !SINGLE.includes(stored(x.name)) ? "#" + (all.indexOf(x) + 1) : "";
      };
      const suggest = () => {
        const q = plainText(name.value.trim()), used = drafts.filter(o => o !== x).map(o => stored(o.name)).filter(o => SINGLE.includes(o));
        if (kind === "link") used.push("Lien");
        const pool = everyField.filter(k => !used.includes(k)).map(k => [k, plainText(tr(k))]);
        const found = q ? [...pool.filter(([, l]) => l.startsWith(q)), ...pool.filter(([, l]) => !l.startsWith(q) && l.includes(q))] : pool;
        d.querySelector(".popup")?.remove();
        // nothing to suggest once the name is exactly a known one
        if (!found.length || found.length === 1 && found[0][1] === q) return;
        popup(name, el("div", "list", ...found.slice(0, 40).map(([k]) => {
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
      value.oninput = () => { x.value = value.value; show(); };
      const grip = el("span", "grip", icon("list", 11)), out = action("", "bare", () => { drafts = drafts.filter(o => o !== x); drawLines(); });
      out.append(icon("close", 12));
      out.title = tr("Retirer");
      out.setAttribute("aria-label", tr("Retirer"));
      grip.title = tr("Glisser pour changer l'ordre");
      const row = el("div", "draft", grip, el("label", "name", pic, name, number), value, out);
      if (fixed(x)) grip.style.visibility = "hidden";
      grip.onpointerdown = e => { e.preventDefault(); grip.setPointerCapture(e.pointerId); row.classList.add("dragged"); };
      grip.onpointermove = e => {
        if (!grip.hasPointerCapture(e.pointerId)) return;
        // the line goes where the pointer is, above the source and the tags
        const list = [...lines.children], last = drafts.filter(o => !fixed(o)).length - 1, from = list.indexOf(row);
        const to = Math.max(0, Math.min(last, Math.floor((e.clientY - lines.getBoundingClientRect().top) / (lines.offsetHeight / list.length))));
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
    if (!name) return title.focus();
    if (kind === "link" && !where && !i) return address.focus();
    const v = values();
    if (!v) return;
    const words = text.value.trim() ? text.value : null, url = kind === "link" ? where || null : v.url;
    d.close();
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

  const close = closer(() => d.close());
  const f = el("form", "", el("header", "", el("div", "", el("h2", "", heading), el("p", "soft", i ? tr("Change ce que tu veux, puis enregistre.") : kind === "entity" ? tr("Seule la première case est obligatoire. Tu pourras tout changer ensuite.") : "")), close),
    el("div", "middle",
      kind === "link" ? part(tr("Adresse"), address) : "",
      part(titleName, title),
      i?.file ? el("p", "soft code", `${i.file.name} · ${size(i.file.size)}`) : "",
      kind === "entity" ? part(tr("Type"), grid) : "",
      kind === "text" ? part(tr("Texte"), text) : "",
      part(tr("Détails (facultatif)"), lines, chips),
      ["text", "folder"].includes(kind) ? "" : part(tr("Description (facultative)"), text)),
    el("footer", "", i ? remove(() => { d.close(); toTrash(i.uuid); }, tr("Mettre à la corbeille")) : "", el("span", "gap"), action(tr("Annuler"), "", () => d.close()), save));
  f.onsubmit = send;
  drawTypes();
  drawLines();
  const d = sheet("card-sheet", () => board.focus(), f);
  d.addEventListener("pointerdown", e => { if (!e.target.closest(".popup")) d.querySelector(".popup")?.remove(); });
  // changing a card: nothing is selected, one key must not erase the title
  if (!i) (kind === "link" ? address : title).focus(); else { title.focus(); title.setSelectionRange(title.value.length, title.value.length); }
}
function remove(act, help) {
  const b = action("", "danger", act);
  b.append(icon("trash", 14));
  b.title = help;
  b.setAttribute("aria-label", help);
  return b;
}

// ── Arrows ──
const PRESETS = [tr("résout vers"), tr("appartient à"), tr("possède"), tr("a écrit"), tr("connaît"), tr("utilise"), tr("mentionne"), tr("même personne que"), tr("hébergé par"), tr("publié sur")];
let from = null;
/** The next click on a card draws the arrow. */
function connect(u) {
  from = u;
  select(u);
  board.classList.add("linking");
  toast(tr("Clique sur la carte à relier à « %@ »", byId(u).title), tr("Annuler"), stopLinking);
  clearTimeout(fading);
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
  if (tree.links.some(o => same(o, l)) || await change([{ op: "link", ...l }])) { select(null, l); $("details").querySelector("input")?.focus(); }
}
/** What an arrow means, beside the graph. */
function arrowDetails(l) {
  const box = $("details"), end = u => { const i = byId(u), b = el("button", "other", icon(symbol(i), 13), el("span", "to", i.title)); b.style.color = tint(i); b.onclick = () => reveal(u); return b; };
  box.hidden = !l;
  if (!l) return;
  box.classList.add("link");
  const close = closer(() => select(null));
  box.replaceChildren(el("header", "", el("div", "", el("h2", "", tr("Flèche"))), close), end(l.from), el("p", "soft between", "↓ " + (l.label || tr("sans libellé"))), end(l.to));
  if (!writable) return;
  const label = el("input"), say = text => { if (text !== l.label) change([{ op: "relabel", from: l.from, to: l.to, label: text }]); };
  label.value = l.label;
  label.dir = "auto";
  label.maxLength = 120;
  label.placeholder = tr("résout vers, possède, a écrit…");
  label.setAttribute("aria-label", tr("Ce que la flèche veut dire"));
  label.onkeydown = e => { if (e.key === "Enter") { label.blur(); board.focus(); } };
  label.onchange = () => say(label.value.trim());
  const both = tree.links.some(o => o.from === l.to && o.to === l.from);
  const turn = action(tr("Inverser"), "", async () => { if (await change([{ op: "reverse", from: l.from, to: l.to }])) select(null, { from: l.to, to: l.from }); });
  turn.disabled = both;
  if (both) turn.title = tr("il y a déjà une flèche dans l'autre sens");
  box.append(el("h3", "", tr("Ce que la flèche veut dire")), label,
    el("div", "chips", ...PRESETS.map(p => action(p, p === l.label ? "chip on" : "chip", () => say(p)))),
    el("footer", "", turn, el("span", "gap"), remove(() => unlink(l), tr("Supprimer"))));
}
function unlink(l) {
  select(null);
  change([{ op: "unlink", from: l.from, to: l.to }]);
}

// ── The pointer ──
// On a card: a click selects, a drag moves, a drag with Alt pulls an arrow. Elsewhere a drag moves the view.
let grab = null;
const cardAt = (x, y) => document.elementsFromPoint(x, y).find(e => e.classList?.contains("card"))?.dataset.id ?? null;
const inside = e => { const r = board.getBoundingClientRect(); return world_(e.clientX - r.left, e.clientY - r.top); };
function pull(a, p) {
  const c = place.get(a), s = cardSize(byId(a), tree), g = geometry({ ...c, ...s }, { ...p, w: 2, h: 2 }, false), e = $("pulled");
  e.setAttribute("d", g?.d ?? "");
  e.style.strokeWidth = 1.8 / zoom;
}
board.addEventListener("pointerdown", e => {
  if (e.button > 1) return;
  const card = e.target.closest(".card")?.dataset.id ?? null, n = e.target.closest("[data-link]")?.dataset.link;
  if (from && e.button === 0) { e.preventDefault(); if (card) link(from, card); else stopLinking(); return; }
  const free = writable && e.button === 0 && card;
  grab = { x: e.clientX, y: e.clientY, pan, card, link: n === undefined ? null : tree.links[n], moved: false,
    way: free && e.altKey ? "pull" : free && !tree.flags.get(card)?.locked ? "card" : "view", at: card && { ...place.get(card) } };
  board.setPointerCapture(e.pointerId);
});
let frame = 0;
board.addEventListener("pointermove", e => {
  if (from) return pull(from, inside(e));
  if (!grab) return;
  const dx = e.clientX - grab.x, dy = e.clientY - grab.y;
  if (!grab.moved && Math.hypot(dx, dy) < 4) return;
  grab.moved = true;
  if (grab.way === "pull") return pull(grab.card, inside(e));
  board.classList.add("moving");
  if (grab.way === "view") {
    pan = { x: grab.pan.x + dx, y: grab.pan.y + dy };
    return view();
  }
  const p = { x: grab.at.x + dx / zoom, y: grab.at.y + dy / zoom }, c = cardOf(grab.card);
  place.set(grab.card, p);
  Object.assign(c.style, { left: p.x + "px", top: p.y + "px", zIndex: 1 });
  frame ||= requestAnimationFrame(() => { frame = 0; if (current) drawLinks(); });
});
board.addEventListener("pointerup", e => {
  const g = grab;
  if (!g) return;
  grab = null;
  if (!g.moved) { if (g.link) select(null, g.link); else select(g.card); } else if (g.way === "card") {
    const p = place.get(g.card);
    late = null;
    change(moved(g.card, p.x, p.y));
  } else if (g.way === "pull") {
    $("pulled").removeAttribute("d");
    const to = cardAt(e.clientX, e.clientY);
    // in the void: a new card, already linked
    if (to) link(g.card, to); else menu(e.clientX, e.clientY, [kinds(inside(e), g.card)]);
  }
});
board.addEventListener("lostpointercapture", () => {
  // let go by the system in the middle of a drag: the card goes back
  const stopped = grab?.moved && grab.way === "card" ? grab : null;
  grab = null;
  board.classList.remove("moving");
  $("pulled").removeAttribute("d");
  if (stopped) { place.set(stopped.card, stopped.at); const c = cardOf(stopped.card); if (c) Object.assign(c.style, { left: stopped.at.x + "px", top: stopped.at.y + "px" }); drawLinks(); }
  if (late && !waiting) { const d = late; late = null; paint(d); }
});
board.addEventListener("dblclick", e => {
  if (!writable) return;
  const u = cardAt(e.clientX, e.clientY);
  if (u) editCard(byId(u));
  else if (!arrow) editCard(null, "entity", inside(e));
});
board.addEventListener("contextmenu", e => {
  if (!writable) return;
  stopLinking();
  const u = e.target.closest(".card")?.dataset.id, n = e.target.closest("[data-link]")?.dataset.link;
  // with the keyboard, the menu key gives no place
  const r = e.target.getBoundingClientRect(), x = e.clientX || r.left + 20, y = e.clientY || r.top + 20;
  if (u) { select(u); cardMenu(byId(u), x, y); } else if (n !== undefined) { const l = tree.links[n]; select(null, l); menu(x, y, [[["pencil", tr("Modifier"), () => $("details").querySelector("input")?.focus()]], [["trash", tr("Supprimer"), () => unlink(l), true]]]); } else menu(x, y, [kinds(inside(e))]);
});
/** The keys of the graph that change something. True: done with. */
function editing(e) {
  if (e.key === "Escape") return closeMenu() || stopLinking();
  if (!writable) return false;
  const k = e.key.toLowerCase(), ctrl = e.ctrlKey || e.metaKey;
  if ((e.key === "Delete" || e.key === "Backspace") && !ctrl) { if (selected) toTrash(selected); else if (arrow) unlink(arrow); return true; }
  if (ctrl && k === "z") { step(e.shiftKey ? "redo" : "undo"); return true; }
  if (ctrl && k === "y") { step("redo"); return true; }
  return false;
}

button("plus", "plus", tr("Ajouter"), () => { const r = $("plus").getBoundingClientRect(); menu(r.left, r.top - 196, [kinds()]); });
button("undo", "undo", tr("Annuler"), () => step("undo"));
button("redo", "redo", tr("Rétablir"), () => step("redo"));

show("welcome");
invoke("given").then(p => p && choose(p));
