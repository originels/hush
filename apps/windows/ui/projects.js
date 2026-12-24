// The first page of an open vault: its projects, and what can be done with one: its name, a file to give or to keep, its
// end (HomePage.swift, InvestigationActions.swift and BackupViews.swift, on the Mac).

/** The projects of the open vault, as it last listed them. */
let shelf = [];

/** The band at the top of a page. */
const hero = (title, about, ...trailing) => el("header", "hero", el("div", "words", el("h1", "", title), el("p", "soft", about)), ...trailing);
const nothing = (symbol, title, detail, ...more) => el("div", "nothing", icon(symbol, 30), title && el("strong", "", title), detail && el("p", "soft", detail), ...more);

let starting = false;
/** Draws the page for this vault; `stay`: without leaving the project on screen. */
function home(now, stay = false) {
  vault = now;
  shelf = now.projects;
  const n = shelf.length, kind = now.encrypted ? tr("chiffré") : tr("non chiffré");
  const gear = tool("gear", tr("Réglages"), () => settings()), lock_ = tool("lock", tr("Verrouiller"), lock);
  const add = push("plus", tr("Ajouter un projet"), "main", () => {
    const r = add.getBoundingClientRect(), m = menu(r.right, r.bottom + 6, [[["pencil", tr("Nouveau projet"), startProject], ["folder.plus", tr("Avec un fichier ou une invitation…"), addFromFile]]]);
    m.style.left = r.right - m.offsetWidth + "px";
  });
  gear.classList.add("button");
  lock_.classList.add("button");
  const list = [...shelf].sort((a, b) => (b.overview?.changed ?? "").localeCompare(a.overview?.changed ?? ""));
  const grid = el("div", "grid", starting ? newProject() : "", ...list.map(projectTile));
  $("home").replaceChildren(hero(tr("Bonjour %@", account?.name ?? ""), n ? `${now.name} (${kind}) · ${tr("%lld projets.", n)}` : tr("Ton coffre est prêt."), gear, lock_, add), n || starting ? grid : firstProject());
  if (stay) return;
  show("home");
  $("home").querySelector("form input")?.focus();
}
function startProject() {
  starting = shelf.length > 0;
  home(vault);
}
async function makeProject(title) {
  if (!title) return;
  try {
    const uuid = await invoke("create_project", { title });
    starting = false;
    project({ uuid, title });
  } catch (e) { toast(wrong(e)); }
}
const titleBox = label => { const i = el("input"); Object.assign(i, { placeholder: label, maxLength: 120, autocomplete: "off", spellcheck: false, dir: "auto" }); i.setAttribute("aria-label", label); return i; };
/** The new project, in the place of its card. */
function newProject() {
  const box = titleBox(tr("Titre du projet")), go = el("button", "button main", tr("Créer")), stop = () => { starting = false; home(vault); };
  const f = el("form", "fresh", heading(tr("Nouveau projet")), box, el("div", "row end", action(tr("Annuler"), "", stop), go));
  go.disabled = true;
  box.oninput = () => { go.disabled = !box.value.trim(); };
  f.onkeydown = e => { if (e.key === "Escape") stop(); };
  f.onsubmit = e => { e.preventDefault(); makeProject(box.value.trim()); };
  return f;
}
function firstProject() {
  const box = titleBox(tr("Titre du premier projet")), f = el("form", "row", box, el("button", "button main", tr("Créer")));
  f.onsubmit = e => { e.preventDefault(); makeProject(box.value.trim()); };
  return nothing("folder.plus", tr("Aucun projet pour l'instant"), tr("Un projet rassemble tout ce que tu trouves sur un sujet : notes, liens, fichiers, entités, et les flèches qui les relient."), f);
}
function projectTile(p) {
  const o = p.overview, title = el("strong", "", p.title), about = el("div", "about", el("span", "row", title, p.copy ? el("em", "mine", icon("copy", 10), tr("Ma copie")) : ""));
  title.dir = "auto";
  if (o) {
    const what = [tr("%lld éléments", o.items.length)];
    if (o.tree.links?.length) what.push(tr("%lld liens", o.tree.links.length));
    if (o.members > 1) what.push(tr("%lld membres", o.members));
    about.append(el("span", "", what.join(" · ")), el("em", "", tr("Modifié %@", ago(o.changed))));
  }
  const tile = el("button", "tile", el("div", "map", o ? preview(o) : ""), about);
  tile.onclick = () => project(p);
  const more = tool("more", tr("Renommer, partager, sauvegarder ou supprimer le projet"), () => { const r = more.getBoundingClientRect(); projectMenu(p, r.left, r.bottom + 4); }, 15);
  more.classList.add("more");
  const box = el("div", "place", tile, more);
  box.oncontextmenu = e => { const r = more.getBoundingClientRect(); projectMenu(p, e.clientX || r.left, e.clientY || r.bottom + 4); };
  return box;
}
/** A box to choose a file, or drop it. */
function addFromFile() {
  const box = el("button", "drop", icon("folder.plus", 22), el("strong", "", tr("Choisir un fichier…")), el("small", "soft", tr("Un partage ou ta sauvegarde (.hush). Tu peux aussi le glisser ici.")));
  box.onclick = async () => { const p = await invoke("pick", { keyfile: false }); if (p) { d.close(); fromFile(p); } };
  const d = sheet("small from-file", () => {}, el("header", "", el("h2", "", tr("Ajouter un projet")), closer(() => d.close())), box, invitation(() => d, on => { box.hidden = on; }));
}
/** Projects from a backup or a share, into the open vault. */
async function fromFile(p) {
  try { receive(await invoke("info", { path: p })); } catch (e) { toast(wrong(e)); }
}
/** Files let go on the window: what they are for depends on the page (app/src/main.rs calls this). */
function dropped(what, paths) {
  const top = [...document.querySelectorAll("dialog[open]")].at(-1), here = !top ? true : top.classList.contains("from-file");
  document.body.classList.toggle("dropping", what === "over" && here && ($("project").hidden || writable));
  if (what !== "drop" || !here || !paths.length) return;
  if (!$("project").hidden) { if (!top && writable) (page === "files" ? keepFiles : addFiles)(paths); return; }
  const p = paths.find(p => /\.hush$/i.test(p));
  if (!p) return toast(tr("Hush ouvre les fichiers .hush."));
  top?.close();
  if (!$("home").hidden) fromFile(p); else choose(p);
}

function projectMenu(p, x, y) {
  menu(x, y, [
    [["pencil", tr("Renommer…"), () => rename(p)], ["share", tr("Partager…"), () => pack("share", p)], ["disk", tr("Sauvegarder…"), () => pack("backup", p)]],
    [["trash", tr("Supprimer le projet…"), () => dropProject(p), true]],
  ]);
}
const mayWrite = () => signed().catch(e => { toast(wrong(e)); return false; });

async function rename(p) {
  if (!await mayWrite()) return;
  const l = await form(tr("Renommer le projet"), tr("Le nouveau nom est gardé dans l'historique et arrive chez les autres membres à la prochaine synchro."),
    [{ label: tr("Titre du projet"), value: p.title, max: 120 }], tr("Renommer"), async ([title]) => {
      if (title === p.title) return null;
      try { return await invoke("rename_project", { inv: p.uuid, title }); } catch (e) { throw e?.code === "refused" ? new Error(NOT_YOURS) : e; }
    });
  if (l) home(l);
  return l;
}
async function dropProject(p) {
  if (!await ask(tr("Supprimer « %@ » ?", p.title), tr("Le projet disparaît de ce coffre. Les autres membres gardent leur copie, et tu ne recevras plus ses mises à jour. Son contenu reste dans le fichier jusqu'au prochain ménage."), tr("Supprimer"), "danger")) return;
  try { if (current === p.uuid) { await pending; leave(); } home(await invoke("delete_project", { inv: p.uuid })); } catch (e) { toast(wrong(e)); }
}

/** « very weak · … »: how long a password would hold. */
function lasts(t) {
  const m = t.match(/^(\d+) (minutes|heures|jours|ans)$/);
  if (!m) return tr(t);
  const n = Number(m[1]);
  return { minutes: () => tr("%lld minutes", n), heures: () => tr("%lld heures", n), jours: () => tr("%lld jours", n), ans: () => tr("%lld ans", n) }[m[2]]();
}

/** Two boxes for a new password, and how long it would hold between them. `changed`: called when `good` may have changed. */
function newPassword(label, changed) {
  let strong = false, asked = 0;
  const box = label => {
    const i = el("input");
    Object.assign(i, { type: "password", placeholder: label, autocomplete: "off", spellcheck: false });
    i.setAttribute("aria-label", label);
    return i;
  };
  const one = box(label), two = box(tr("Encore une fois")), bar = el("i", ""), rate = el("small", ""), strength = el("div", "strength", el("div", "bar", bar), rate), differ = el("small", "differ", tr("Les deux mots de passe sont différents."));
  strength.hidden = differ.hidden = true;
  const check = () => { differ.hidden = !two.value || one.value === two.value; changed(); };
  one.oninput = async () => {
    const mine = ++asked, value = one.value;
    strong = false;
    check();
    strength.hidden = !value;
    if (!value) return;
    const s = await invoke("strength", { password: value });
    if (mine !== asked) return;
    strong = s.acceptable;
    strength.dataset.level = s.acceptable ? "good" : s.bits >= 40 ? "fair" : "low";
    bar.style.width = Math.min(100, s.bits) + "%";
    const label = tr(s.label);
    rate.textContent = tr("%@ · cassage estimé : %@", label[0].toLocaleUpperCase(lang) + label.slice(1), lasts(s.crack_time));
    check();
  };
  two.oninput = check;
  return { boxes: [one, two, strength, differ], good: () => strong && one.value === two.value, value: () => one.value, clear: () => { one.value = two.value = ""; strong = false; strength.hidden = differ.hidden = true; } };
}

/** Writes projects in a file, `first` alone to begin with. A share is for someone else, opened by a code; a backup is for oneself, by a password. */
async function pack(kind, first) {
  // both are signed with this device's account
  if (!await mayWrite()) return;
  const share = kind === "share", chosen = new Set(first ? [first.uuid] : shelf.map(p => p.uuid)), list = el("div", "body"), error = el("p", "wrong");
  const title = el("h2", "", share ? tr("Partager") : tr("Sauvegarder")), about = el("p", "soft", share ? tr("Un seul fichier, ouvert par un seul code.") : tr("Pour toi. Tu retrouves ton rôle sur un autre appareil."));
  const go = el("button", "button main", share ? tr("Partager…") : tr("Sauvegarder…")), cancel = action(tr("Annuler"), "", () => d.close());
  let working = false, done = false;
  error.setAttribute("role", "alert");

  const lock2 = newPassword(tr("Une phrase de 6 mots ou plus"), () => check());
  const check = () => { go.disabled = working || !chosen.size || !share && !lock2.good(); };

  const all = el("button", "all"), allOn = () => chosen.size === shelf.length;
  all.type = "button";
  all.hidden = shelf.length < 2;
  function draw() {
    all.textContent = allOn() ? tr("Tout décocher") : tr("Tout cocher");
    list.replaceChildren(...shelf.map(p => {
      const b = el("input"), name = el("strong", "", p.title);
      b.type = "checkbox";
      b.checked = chosen.has(p.uuid);
      name.dir = "auto";
      b.onchange = () => { if (b.checked) chosen.add(p.uuid); else chosen.delete(p.uuid); all.textContent = allOn() ? tr("Tout décocher") : tr("Tout cocher"); check(); };
      return el("label", "tick", b, el("span", "", name, p.copy ? el("small", "", tr("Ma copie")) : ""));
    }));
    check();
  }
  all.onclick = () => { const on = !allOn(); chosen.clear(); if (on) shelf.forEach(p => chosen.add(p.uuid)); draw(); };

  const f = el("form", "", el("div", "row head", el("h3", "", tr("Projets")), all), list,
    ...share ? [el("small", "soft", tr("La personne verra tout ce que ces projets contiennent, même les anciennes versions, la corbeille et les pseudos des membres.")), el("small", "soft", tr("Un partage ne se reprend pas : elle garde sa copie, en fait ce qu'elle veut et peut la donner."))]
      : [el("h3", "", tr("Mot de passe de la sauvegarde")), ...lock2.boxes, el("small", "soft", tr("Si tu l'oublies, la sauvegarde est perdue. Et qui a le fichier avec son mot de passe peut prendre ta place : garde-les pour toi."))],
    error, buttons(cancel, go));
  f.onsubmit = async e => {
    e.preventDefault();
    if (go.disabled || working) return;
    working = f.inert = true;
    error.textContent = "";
    const one = chosen.size === 1 ? shelf.find(p => chosen.has(p.uuid))?.title : null, label = go.textContent;
    try {
      const name = share ? tr("%@ — partage.hush", one ?? tr("Projets")) : tr("%@ — sauvegarde.hush", one ?? tr("Projets"));
      const path = await invoke("place", { name: name.replace(/\.hush$/, "").replace(/[\\/:*?"<>|]/g, " ").trim() });
      if (!path) return;
      go.textContent = share ? tr("Partage…") : tr("Sauvegarde…");
      const code = share ? await invoke("share", { invs: [...chosen], path }) : await invoke("back_up", { invs: [...chosen], path, password: lock2.value() });
      finish(path.split(/[\\/]/).pop(), code);
    } catch (x) { error.textContent = wrong(x); } finally {
      working = f.inert = false;
      if (!done) { go.textContent = label; check(); }
    }
  };
  function finish(file, code) {
    done = true;
    lock2.clear();
    title.textContent = share ? tr("Partage enregistré") : tr("Sauvegarde enregistrée");
    about.textContent = file;
    const ok = action(tr("Fermer"), "main", () => { done = false; d.close(); }), inside = [];
    if (share) {
      const shown = el("input", "secret"), copy = action(tr("Copier"), "", () => {
        shown.select();
        if (document.execCommand("copy")) copy.textContent = tr("Copié");
      });
      Object.assign(shown, { readOnly: true, value: code });
      shown.setAttribute("aria-label", tr("Code"));
      inside.push(el("h3", "", tr("Code")), el("div", "row", shown, copy), el("p", "soft", tr("Donne le fichier et le code par deux chemins différents. Hush ne garde pas ce code : une fois cette fenêtre fermée, tu ne le reverras plus.")));
    }
    f.replaceWith(el("div", "result", ...inside, buttons(ok)));
    ok.focus({ focusVisible: false });
  }
  const d = sheet("small receive pack", lock2.clear, title, about, f);
  // not while the file is written, nor by mistake over a code that will not be seen again
  const shut = d.close;
  d.close = v => { if (!working && !(done && share)) shut(v); };
  draw();
  if (!share) lock2.boxes[0].focus();
}
