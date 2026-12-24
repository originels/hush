// What shows when no vault is open: the last one, ready for its password, with the others under it. The first time, one's
// account, then a choice between making a vault and opening a file (WelcomeView.swift and AccountViews.swift, on the Mac).

let recents = [], chosen = null, arriving = null, waiting_ = null;
const others = () => memory.get("recent", []);
const remember = p => memory.set("recent", [p, ...others().filter(x => x !== p)].slice(0, 6));
const column = (...x) => $("welcome").replaceChildren(el("div", "column", ...x));

async function welcome() {
  if (!account) return accountStart();
  const all = await Promise.all(others().map(path => invoke("info", { path }).catch(() => null)));
  recents = all.filter(i => i?.header.purpose === "vault");
  chosen = recents.find(i => i.path === chosen?.path) ?? recents[0] ?? null;
  drawWelcome();
  show("welcome");
  $("password")?.focus();
}
function drawWelcome(message) {
  if (chosen) column(...unlockPart(message), ...otherVaults());
  else column(logo(72), el("div", "said", el("h1", "", "Hush"), el("p", "soft", tr("Tes projets, rangés, reliés et gardés secrets."))), arrivingBox(),
    el("div", "starts", start("plus", tr("Créer mon coffre"), tr("Un fichier chiffré sur ton ordinateur, qui garde tous tes projets."), newVault), start("folder", tr("Ouvrir un fichier…"), tr("Un coffre que tu as déjà, un partage ou une sauvegarde."), openVault)), wrongLine(message));
  $("welcome").append(bottom());
}
const wrongLine = t => { const e = el("p", "wrong", t ?? ""); e.id = "wrong"; e.setAttribute("role", "alert"); return e; };
function start(symbol, title, detail, act) {
  const b = el("button", "start", icon(symbol, 17), el("span", "words", el("strong", "", title), el("small", "", detail)));
  b.onclick = act;
  return b;
}
function bottom() {
  const who = el("button", "me", portrait(20), handle(account));
  who.title = tr("Réglages");
  who.onclick = () => settings("account");
  return el("footer", "", who, el("span", "gap"), ...chosen ? [push("folder", tr("Ouvrir un fichier…"), "", openVault), push("plus", tr("Nouveau coffre…"), "", newVault)] : []);
}
/** The file that waits for a vault. */
function arrivingBox() {
  if (!arriving) return "";
  return el("div", "arriving", icon("disk", 17), el("div", "words", el("strong", "", arriving.path.split(/[\\/]/).pop()), el("small", "", tr("Ouvre ou crée ton coffre : ce fichier s'ouvrira juste après, pour y ajouter ses projets."))), action(tr("Annuler"), "", () => { arriving = null; drawWelcome(); }));
}
function otherVaults() {
  const list = recents.filter(i => i !== chosen).slice(0, arriving ? 2 : 4);
  if (!list.length) return [];
  const drop = i => { memory.set("recent", others().filter(p => p !== i.path)); recents = recents.filter(x => x !== i); drawWelcome(); };
  return [el("div", "others", heading(tr("Autres coffres")), ...list.map(i => {
    const b = el("button", "", icon(i.header.encrypted ? "lock" : "unlock", 12), el("span", "words", el("strong", "", i.name), el("small", "", i.folder))), out = tool("close", tr("Retirer de la liste (le fichier reste sur ton ordinateur)"), () => drop(i), 10);
    b.onclick = () => choose(i.path);
    const row = el("div", "vault", b, out);
    row.oncontextmenu = e => menu(e.clientX || 60, e.clientY || 60, [[["folder", tr("Ouvrir son dossier"), () => invoke("show_folder", { path: i.path }).catch(x => toast(wrong(x)))], ["close", tr("Retirer de la liste"), () => drop(i)]]]);
    return row;
  }))];
}

/** The last vault: its password, or two pieces of its recovery code. */
function unlockPart(message) {
  const h = chosen.header, title = el("h1", "small", chosen.name), state = el("p", "state", icon(h.encrypted ? "lock" : "unlock", 11), `${h.encrypted ? tr("Chiffré") : tr("Non chiffré")} · ${chosen.folder}`);
  const password = el("input"), pieces = [el("input"), el("input")], ok = el("button", "button main", h.encrypted ? tr("Déverrouiller") : tr("Ouvrir")), key = push("key", tr("Choisir le fichier clé…"), "", async () => { const p = await invoke("pick", { keyfile: true }); if (p) { keyfile = p; key.lastChild.textContent = p.split(/[\\/]/).pop(); } });
  const code = el("div", "code_", el("small", "soft", tr("Colle deux morceaux du code de secours.")), ...pieces), other = el("button", "forgot"), error = wrongLine(message);
  let keyfile = null, busy_ = false;
  title.dir = "auto";
  state.classList.toggle("open", !h.encrypted);
  password.id = "password";
  Object.assign(password, { type: "password", placeholder: tr("Mot de passe"), autocomplete: "off", spellcheck: false });
  password.setAttribute("aria-label", tr("Mot de passe"));
  for (const p of pieces) { Object.assign(p, { placeholder: "HUSH-…", autocomplete: "off", spellcheck: false }); p.setAttribute("aria-label", tr("Code de secours")); }
  code.hidden = true;
  other.type = "button";
  const turned = () => { password.hidden = !code.hidden; key.hidden = !code.hidden || !h.keyfile; other.textContent = code.hidden ? tr("Mot de passe oublié ? Code de secours") : tr("J'ai mon mot de passe"); };
  other.onclick = () => { code.hidden = !code.hidden; error.textContent = ""; turned(); (code.hidden ? password : pieces[0]).focus(); };
  turned();
  const f = el("form", "", ...h.encrypted ? [password, key, code] : [], error, ok, h.encrypted ? other : "");
  f.onsubmit = async e => {
    e.preventDefault();
    if (busy_) return;
    const by = code.hidden ? null : pieces.map(p => p.value.trim()).filter(Boolean);
    if (h.encrypted && (by ? by.length < 2 : !password.value && !keyfile)) return (by ? pieces[by.length] : password).focus();
    busy_ = f.inert = true;
    error.textContent = "";
    ok.textContent = tr("Ouverture…");
    try { await unlock(chosen.path, h.encrypted && !by ? password.value : null, keyfile, by); } catch (x) {
      busy_ = f.inert = false;
      ok.textContent = h.encrypted ? tr("Déverrouiller") : tr("Ouvrir");
      if (x?.code === "not_a_vault") { arriving = chosen; chosen = null; return drawWelcome(); }
      error.textContent = x?.code === "bad_credentials" && !h.keyfile && !by ? tr("Ce mot de passe n'ouvre pas ce fichier.") : wrong(x);
      (by ? pieces[0] : password).select();
    }
  };
  return [logo(64), el("div", "said", title, state), arrivingBox(), f];
}
async function unlock(path, password, keyfile = null, pieces = null) {
  const v = await invoke("open", { path, password, keyfile, pieces });
  remember(path);
  entered(v);
}
/** A vault is open. The file that waited, if any, is taken up. */
function entered(v) {
  const i = arriving;
  arriving = null;
  starting = false;
  forgetNet();
  home(v);
  tick();
  // no password stays in the page
  $("welcome").replaceChildren();
  if (i) receive(i);
}
/** A file to open: a vault asks for its password; a share or a backup waits for one. */
async function choose(path) {
  if (!account) { waiting_ = path; return; }
  try {
    const i = await invoke("info", { path });
    if (i.header.purpose !== "vault") { arriving = i; drawWelcome(); return; }
    if (!i.header.encrypted) return await unlock(path, null);
    chosen = i;
    if (!recents.some(x => x.path === path)) recents = [i, ...recents];
    chosen = recents.find(x => x.path === path);
    drawWelcome();
    $("password").focus();
  } catch (e) {
    if (e?.code === "not_a_vault") { arriving = await invoke("info", { path }); return drawWelcome(); }
    drawWelcome(wrong(e));
  }
}
const openVault = async () => { const p = await invoke("pick", { keyfile: false }); if (p) choose(p); };

// ── A new vault ──
async function newVault() {
  let path;
  try { path = await invoke("place", { name: tr("Projets") }); } catch (e) { return drawWelcome(wrong(e)); }
  if (!path) return;
  const file = path.split(/[\\/]/).pop(), name = titleBox(tr("Mes projets")), seal = el("input", "switch"), about = el("small", ""), much = el("input"), l = newPassword(tr("Une phrase de 6 mots ou plus"), () => check());
  const ok = el("button", "button main", tr("Créer le coffre")), error = wrongLine(), inside = el("div", "sealed", heading(tr("Mot de passe")), ...l.boxes, el("label", "tick", much, el("span", "", tr("Protection renforcée (1 Gio de mémoire, ouverture plus lente)"))), el("small", "soft", tr("Il n'existe aucun moyen de récupérer un mot de passe oublié. Garde aussi une sauvegarde de tes projets.")));
  const check = () => { ok.disabled = !name.value.trim() || seal.checked && !l.good(); };
  const turned = () => { about.textContent = seal.checked ? tr("Personne ne peut le lire sans le mot de passe.") : tr("Compressé et versionné, mais lisible par quiconque a le fichier."); about.classList.toggle("amber", !seal.checked); inside.hidden = !seal.checked; check(); };
  name.value = file.replace(/\.hush$/i, "");
  name.maxLength = 80;
  seal.type = much.type = "checkbox";
  seal.checked = true;
  seal.setAttribute("role", "switch");
  name.oninput = check;
  seal.onchange = turned;
  turned();
  const f = el("form", "create", heading(tr("Nom")), name, el("label", "seal", el("span", "words", el("strong", "", tr("Chiffrer le coffre")), about), seal), inside, error, el("div", "row end", action(tr("Retour"), "", () => { l.clear(); drawWelcome(); }), ok));
  f.onsubmit = async e => {
    e.preventDefault();
    if (ok.disabled) return;
    f.inert = true;
    error.textContent = "";
    ok.textContent = tr("Création…");
    try {
      const v = await invoke("create", { path, name: name.value.trim(), password: seal.checked ? l.value() : null, paranoid: much.checked });
      l.clear();
      remember(path);
      entered(v);
    } catch (x) { error.textContent = wrong(x); f.inert = false; ok.textContent = tr("Créer le coffre"); }
  };
  column(el("div", "said", logo(40), el("h1", "small", tr("Nouveau coffre")), el("p", "soft", file)), f);
  l.boxes[0].focus();
}

// ── The first time ──
function accountStart() {
  const box = titleBox(tr("Ton pseudo")), ok = el("button", "button main", tr("Créer")), error = wrongLine(), f = el("form", "", el("div", "row", box, ok), error);
  box.maxLength = 32;
  ok.disabled = true;
  box.oninput = () => { ok.disabled = !box.value.trim(); };
  f.onsubmit = async e => {
    e.preventDefault();
    const name = box.value.trim();
    if (!name) return;
    try { account = await invoke("create_account", { name }); } catch (x) { error.textContent = wrong(x); return; }
    await welcome();
    if (waiting_) choose(waiting_);
    waiting_ = null;
  };
  column(logo(64), el("div", "said", el("h1", "small", tr("Créer mon compte")), el("p", "soft", tr("Ton compte reste sur cet ordinateur, à part de tes fichiers. Ni e-mail, ni mot de passe, ni serveur."))), f);
  show("welcome");
  box.focus();
}

/** Closes the vault: nothing of it stays behind. */
async function lock() {
  if (!vault) return;
  closeDetails();
  await pending;
  if (await invoke("unsaved") && !await ask(tr("Des changements ne sont pas enregistrés"), tr("Ils seront perdus si tu continues."), tr("Verrouiller"))) return;
  if (current) leave();
  forgetNet();
  await invoke("close");
  $("home").replaceChildren();
  $("side").replaceChildren();
  shelf = [];
  vault = null;
  starting = false;
  closeMenu();
  welcome();
}

addEventListener("keydown", e => {
  if (!(e.ctrlKey || e.metaKey) || e.altKey || document.querySelector("dialog[open]")) return;
  const k = e.key.toLowerCase(), closed = !$("welcome").hidden && account;
  const act = k === "," ? (account ? () => settings() : null) : k === "l" ? vault && lock : k === "o" ? closed && openVault : k === "n" ? (e.shiftKey ? closed && newVault : !$("home").hidden && startProject) : null;
  if (["o", "n", "l", ",", "r", "p"].includes(k)) e.preventDefault();
  if (act) act();
});

(async () => {
  const back = JSON.parse(sessionStorage.getItem("back") ?? "null");
  sessionStorage.removeItem("back");
  try {
    account = await invoke("account");
    await readFace();
    if (back?.vault) {
      // the language changed: the vault stayed open
      home(await invoke("projects"));
      if (back.current) { await project({ uuid: back.current, title: back.called }); turn(back.page); }
      return settings("app");
    }
    await welcome();
    if (back) return settings("app");
  } catch (e) { column(logo(64), wrongLine(wrong(e))); }
  const p = await invoke("given");
  if (p) choose(p);
})();
