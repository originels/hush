// Taking projects from a file: one's own backup, which gives one's place back, or what someone shared.
// Same steps as on the Mac (ReceiveSheet, in BackupViews.swift): its secret, what to take, what came.

/** A file opened before any vault: it waits for one. */
let arriving = null;

/** The first screen says what the file waits for. */
function arrive(i) {
  arriving = i;
  reset();
  $("arriving").textContent = tr("« %@ » s'ajoute à un coffre. Ouvre le tien, ou crée-en un.", i.name);
  $("arriving").hidden = false;
}
/** A vault is open: the file that waited, if any, is taken up. */
function arrived() {
  const i = arriving;
  arriving = null;
  $("arriving").hidden = true;
  if (i) receive(i);
}

const ROLES = { reader: tr("Lecteur"), writer: tr("Rédacteur"), admin: tr("Admin"), owner: tr("Propriétaire") };
function offered(o) {
  if (o.member) return o.known ? tr("Déjà dans ton coffre : il reçoit ce qui lui manque.") : o.backup ? tr("Tu reprends ta place dans ce projet.") : tr("Tu en es membre : il s'ajoute à ton coffre.");
  return o.copies.length ? tr("Tu en as déjà une copie.") : tr("Tu n'en es pas membre : il devient ton projet à toi, à part de l'original.");
}
function came(r) {
  const counts = [r.added && tr("%lld ajoutés", r.added), r.changed && tr("%lld modifiés", r.changed)].filter(Boolean).join(", ");
  if (r.outcome === "new") return tr("Nouveau projet, %lld éléments", r.added);
  if (r.outcome === "up_to_date") return tr("Déjà à jour : rien de nouveau");
  if (r.outcome === "merged") return counts ? tr("Fusionnée avec ta version : %@", counts) : tr("Fusionnée avec ta version");
  return counts ? tr("Mise à jour : %@", counts) : tr("Mise à jour");
}
function placed(r) {
  if (r.copy) return tr("Ta copie : tu en fais ce que tu veux, l'original ne change pas.");
  if (!r.role || !r.backup) return "";
  return r.restored ? tr("Ta sauvegarde : tu reprends ta place (%@), avec le profil de cet appareil.", ROLES[r.role]) : tr("Une sauvegarde, mais tu as déjà une place ici : tu la gardes (%@).", ROLES[r.role]);
}

/** `i`: what the file says of itself (Session::info). */
async function receive(i) {
  // the projects taken are signed with this device's account
  if (!await signed().catch(e => { $("about").textContent = wrong(e); return false; })) return;
  const kind = i.header.purpose, file = i.path;
  const label = { share: tr("Code du partage"), backup: tr("Mot de passe de la sauvegarde") }[kind] ?? tr("Mot de passe ou code");
  const title = el("h2", "", { share: tr("Un partage"), backup: tr("Ta sauvegarde") }[kind] ?? tr("Ajouter un projet"));
  const secret = el("input"), body = el("div", "body"), error = el("p", "wrong"), foot = el("div", "row end");
  Object.assign(secret, { type: kind === "share" ? "text" : "password", placeholder: label, autocomplete: "off", spellcheck: false });
  secret.setAttribute("aria-label", label);
  error.setAttribute("role", "alert");
  const cancel = action(tr("Annuler"), "", () => d.close()), go = el("button", "button main"), f = el("form", "", body, error, foot);
  let working = false, next = look, offers = [];
  const ways = new Map(), chosen = new Set();

  async function run(what, doing) {
    if (working) return;
    const said = go.textContent;
    working = f.inert = true;
    go.textContent = doing;
    error.textContent = "";
    let failed = false;
    try { await what(); } catch (e) {
      failed = true;
      go.textContent = said;
      error.textContent = e?.code !== "bad_credentials" ? wrong(e) : { share: tr("Ce code n'ouvre pas ce fichier."), backup: tr("Ce mot de passe n'ouvre pas ce fichier.") }[kind] ?? tr("Ce mot de passe ou ce code n'ouvre pas ce fichier.");
    } finally { working = f.inert = false; }
    if (failed && next === look) secret.select(); else if (!failed) go.focus({ focusVisible: false });
  }
  const pickOne = (type, name, on, text, detail, act) => {
    const box = el("input"), line = el("label", "tick", box, el("span", "", el("strong", "", text), detail && el("small", "", detail)));
    Object.assign(box, { type, name, checked: on });
    box.onchange = () => act(box.checked);
    return line;
  };
  async function look() {
    offers = await invoke("look_into", { path: file, secret: secret.value });
    for (const o of offers) { chosen.add(o.investigation); ways.set(o.investigation, o.copies[0]?.investigation ?? null); }
    body.replaceChildren(...offers.map(o => {
      const id = o.investigation, more = el("div", "ways");
      if (!o.member && o.copies.length) {
        more.append(...o.copies.map(c => pickOne("radio", id, ways.get(id) === c.investigation, tr("Mettre à jour « %@ »", c.title), tr("Ajoute les nouveautés sans effacer tes changements."), () => ways.set(id, c.investigation))),
          pickOne("radio", id, false, tr("Créer une autre copie"), "", () => ways.set(id, null)));
      }
      return el("div", "came", pickOne("checkbox", "", true, o.title, offered(o), on => {
        if (on) chosen.add(id); else chosen.delete(id);
        more.hidden = !on;
        go.disabled = !chosen.size;
      }), more.children.length ? more : "");
    }));
    next = take;
    go.textContent = tr("Ajouter à mon coffre");
    go.disabled = !chosen.size;
  }
  async function take() {
    const got = await invoke("receive", { path: file, secret: secret.value, picks: [...chosen].map(id => ({ investigation: id, update: ways.get(id) })) });
    secret.value = "";
    title.textContent = tr("C'est dans ton coffre");
    body.replaceChildren(...got.map(r => el("div", "came done", icon(r.conflicts ? "exclamationmark.triangle" : "check", 16),
      el("div", "", el("strong", "", r.title), el("small", "", came(r)), placed(r) && el("small", r.restored ? "mine" : "", placed(r)), r.conflicts ? el("small", "amber", tr("Conflits à trancher : %lld", r.conflicts)) : ""),
      action(tr("Ouvrir"), "", () => { d.close(); project({ uuid: r.investigation, title: r.title }); }))));
    next = null;
    cancel.remove();
    go.textContent = tr("Fermer");
    home(await invoke("projects"));
  }

  f.onsubmit = e => {
    e.preventDefault();
    if (!next) d.close();
    else if (next === take ? chosen.size : secret.value) run(next, next === take ? tr("Ajout…") : tr("Ouverture…"));
  };
  body.append(secret, kind === "share" ? el("small", "soft", tr("Les 20 caractères donnés avec le fichier.")) : "");
  go.textContent = tr("Continuer");
  foot.append(cancel, go);
  const d = sheet("small receive", () => { secret.value = ""; }, title, el("p", "soft", file.split(/[\\/]/).pop()), f);
  // the projects are being written: the window stays until it is known how it went
  const shut = d.close;
  d.close = v => { if (!working) shut(v); };
  secret.focus();
}

$("receive").append(icon("folder", 14), tr("Ouvrir une sauvegarde…"));
$("receive").onclick = async () => {
  const p = await invoke("pick", { keyfile: false });
  if (!p) return;
  try { receive(await invoke("info", { path: p })); } catch (e) { $("about").textContent = wrong(e); }
};

show("welcome");
invoke("given").then(p => p && choose(p));
