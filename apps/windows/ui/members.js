// The members of a project, beside the bar, in four tabs: who is in and who waits at the door, the invitations, the
// rules, and the signed decisions (MembersPanel.swift, on the Mac). The core checks again who may do what.

/** The open project's members, decisions, links and requests, as the core last said them. */
let crew = null, crewAt = null, crewTab = "people", memberOpen = null, oldLinks = false, former = false, everyDecision = false, nickname = null;
const faces_ = new Map();
const ROLE_NOTES = { reader: tr("Lit et reçoit les changements, n'écrit rien."), writer: tr("Écrit, fait des points de sauvegarde, tranche les conflits."), admin: tr("Invite, change les rôles, exclut les lecteurs et rédacteurs."), owner: tr("Tout, nomme les admins, transmet le projet.") };
const RANKS = ["reader", "writer", "admin", "owner"];
const atLeast = (role, need) => RANKS.indexOf(role ?? "") >= RANKS.indexOf(need);
/** In a sentence: German keeps its capitals. */
const roleSaid = r => lang === "de" ? ROLES[r] : ROLES[r].toLocaleLowerCase(lang);
const onDay = (d, dateStyle = "medium") => new Intl.DateTimeFormat(lang, { dateStyle }).format(new Date(d));

async function readCrew() {
  const inv = current;
  try {
    const got = await invoke("members", { inv });
    if (inv !== current) return;
    if (crewAt === inv) knocks(got.requests);
    crew = got;
    crewAt = inv;
  } catch {
    // no account yet: there is nobody to be here
    if (inv === current) crew = null;
  }
  drawCrew();
}
function forgetCrew() {
  crew = memberOpen = nickname = null;
  crewAt = null;
  saying = "";
  shownNet = "";
  oldLinks = former = everyDecision = false;
  crewTab = "people";
  for (const url of faces_.values()) if (url) URL.revokeObjectURL(url);
  faces_.clear();
}
function drawCrew() {
  drawSide();
  // the history shows the members' pictures
  if (panel === "members" || panel === "history") drawPanel();
}
/** Someone new at the door is told of, whichever panel is open. */
function knocks(now) {
  const before = new Set(crew?.requests.map(r => r.link + r.key)), r = now.find(r => !before.has(r.link + r.key));
  if (r) news(tr("%@ attend en salle d'attente.", tagged(r.name, r.fingerprint)));
}
/** Who knocked while Tor was up; a link's count moves when someone comes in by it. */
function atDoor(door) {
  if (!crew || crewAt !== current) return;
  const said = JSON.stringify, same_ = ["requests", "alerts", "links"].every(k => said(door[k]) === said(crew[k]));
  if (same_) return;
  knocks(door.requests);
  Object.assign(crew, door);
  drawCrew();
}
async function decide(what) {
  const inv = current;
  try {
    if (!account && !await signed()) return false;
    await pending;
    const got = await invoke("decide", { inv, what });
    if (inv !== current) return false;
    crew = got;
    // what one may do here may have changed
    await refresh(inv);
    return true;
  } catch (e) {
    if (inv === current) { toast(wrong(e)); readCrew(); }
    return false;
  }
}

// ── Names ──
const printOf = key => crew?.prints?.[key] ?? "";
/** « renard#7F3A » in a sentence. A « # » or an unseen character in the name could pass for someone else's end. */
function tagged(name, end) {
  const clean = name.replace(/[#\p{Cc}\u200B-\u200F\u2028-\u202E\u2060-\u2069\uFEFF]/gu, "").trim();
  return `\u2068${clean}#${end.slice(0, 4)}\u2069`;
}
const memberName = key => { const m = crew.view.members.find(m => m.key === key); return m ? tagged(m.name, m.fingerprint) : printOf(key).slice(0, 4) || "?"; };
function memberFace(m) {
  if (m.me) return portrait(34);
  const e = el("span", "portrait other", m.name.slice(0, 1).toLocaleUpperCase(lang));
  if (!m.photo) return e;
  const show_ = url => { if (!url) return; const i = new Image(); i.alt = ""; i.src = url; e.replaceChildren(i); }, k = m.key + m.photo;
  if (faces_.has(k)) show_(faces_.get(k)); else {
    const inv = current;
    invoke("member_photo", { inv, key: m.key }).then(b => {
      if (inv !== current || !(b.byteLength ?? b.length)) return;
      if (!faces_.has(k)) faces_.set(k, URL.createObjectURL(new Blob([b], { type: "image/jpeg" })));
      show_(faces_.get(k));
    }).catch(() => {});
  }
  return e;
}

// ── The panel ──
const isIn = m => m.status === "in";
const liveLink = l => l.valid || l.locked && !l.revoked;
const crewWaits = () => !!crew && !!(crew.requests.length || crew.view.pending.length || crew.view.claim || crew.alerts.length);
const mayInvite = () => atLeast(crew.view.my_role, "admin") || crew.view.open;
const inFrame = (...x) => el("div", "framed", ...x);
const hintLine = t => el("p", "hint", t);
function membersPanel() {
  const again = push("sync", "", "", () => syncNow(current)), head_ = el("header", "title", el("strong", "", tr("Membres")), el("small", "", crew?.view.my_role ? tr("Tu es %@", roleSaid(crew.view.my_role)) : ""), el("span", "gap"), again);
  again.disabled = syncing || !net?.enabled;
  again.classList.toggle("turning", syncing);
  again.title = net?.enabled ? tr("Récupère les changements des membres joignables par Tor, et leur donne les tiens") : tr("Active la synchronisation par Tor dans les réglages du coffre");
  again.setAttribute("aria-label", syncing ? tr("Synchronisation…") : tr("Synchroniser"));
  if (!crew) return [head_, el("hr"), nothing("person.2", "", tr("Crée ton compte pour voir les membres de ce projet."), action(tr("Créer mon compte"), "main", () => signed().then(readCrew).catch(e => toast(wrong(e)))))];
  if (mayInvite()) {
    const invite = push("person.plus", tr("Inviter…"), "main", newLink);
    invite.title = tr("Crée un lien d'invitation pour ce projet");
    head_.append(invite);
  }
  const counts = { people: crew.view.members.filter(isIn).length, links: crew.links.filter(liveLink).length };
  const tabs = el("div", "tabs", ...[["people", tr("Membres")], ["links", tr("Invitations")], ["rules", tr("Règles")], ["decisions", tr("Décisions")]].map(([k, t]) => {
    const dot = k === "people" && crewWaits() ? el("i", "dot") : "", b = el("button", k === crewTab ? "on" : "", el("span", "", t), dot || (counts[k] ? el("small", "", counts[k].toLocaleString(lang)) : ""));
    if (dot) { dot.title = tr("Quelque chose attend une réponse"); b.setAttribute("aria-label", `${t}, ${dot.title}`); }
    b.setAttribute("aria-pressed", k === crewTab);
    b.onclick = () => { crewTab = k; drawPanel(); $("panel").querySelector(".list").scrollTop = 0; };
    return b;
  }));
  return [head_, tabs, el("hr"), el("div", "list", ...{ people: peopleTab, links: linksTab, rules: rulesTab, decisions: decisionsTab }[crewTab]())];
}
function banner(symbol, title, text, ...more) { return el("div", "banner", icon(symbol, 16), el("div", "words", el("strong", "", title), el("p", "soft", text), ...more)); }
const foldLine = (text, open, act) => { const b = el("button", open ? "fold open" : "fold", icon("chevron", 10), el("span", "", text)); b.setAttribute("aria-expanded", open); b.onclick = act; return b; };

function peopleTab() {
  const v = crew.view, mine_ = v.my_role, out = [], gone = v.members.filter(m => !isIn(m));
  if (v.open) out.push(el("div", "aside", icon("info", 13), hintLine(tr("Projet d'avant les signatures : les rôles ne sont pas encore vérifiés. Ils le seront dès qu'un membre écrit avec cette version de Hush."))));
  if (v.claim) {
    const who = memberName(v.claim.key), when = onDay(v.claim.effective, "long");
    out.push(mine_ === "owner" ? banner("warning", tr("%@ réclame le projet", who), tr("Il passera à %@ le %@ si tu ne dis rien d'ici là.", who, when), action(tr("Je suis toujours là"), "main", () => decide({ op: "alive" })))
      : el("div", "aside", icon("clock", 13), hintLine(tr("%@ a réclamé le projet : il lui reviendra le %@ si le propriétaire ne répond pas.", who, when))));
  }
  for (const p of v.pending) out.push(banner("person.2", tr("%@ veut exclure %@", tagged(p.by, printOf(p.by_key)), tagged(p.name, printOf(p.key))), tr("Il faut l'accord d'un second admin ou du propriétaire."),
    atLeast(mine_, "admin") && p.by_key !== v.my_key ? action(tr("Accepter l'exclusion"), "danger", () => decide({ op: "approve", decision: p.decision })) : ""));
  if (crew.alerts.length) out.push(inFrame(el("div", "row alerting", icon("warning", 13), el("strong", "", tr("Alertes")), el("span", "gap"), action(tr("Effacer"), "", () => decide({ op: "clear_alerts" }))),
    ...crew.alerts.map(a => el("div", "alert", el("small", "", day(a.at)), el("span", "", wrong(a.message))))));
  if (crew.requests.length) out.push(el("section", "", el("h3", "caps", tr("Salle d'attente"), " ", String(crew.requests.length)), inFrame(...crew.requests.map(r => {
    const by = crew.links.find(l => l.id === r.link)?.name ?? tr("lien"), at = el("small", "", tr("par « %@ » · %@", `\u2068${by}\u2069`, day(r.at)));
    return el("div", "one", el("span", "portrait other", r.name.slice(0, 1).toLocaleUpperCase(lang)), el("div", "words", handle(r), at), ...atLeast(mine_, "admin") ? [action(tr("Refuser"), "", () => decide({ op: "refuse", link: r.link, key: r.key })), action(tr("Laisser entrer"), "main", () => decide({ op: "accept", link: r.link, key: r.key }))] : []);
  })), hintLine(tr("Avant de laisser entrer quelqu'un, comparez de vive voix ses 4 caractères. Il reçoit le projet à son prochain essai."))));
  out.push(inFrame(...v.members.filter(isIn).map(memberRow)));
  if (gone.length) out.push(foldLine(tr("%lld anciens membres", gone.length), former, () => { former = !former; drawPanel(); }), former ? inFrame(...gone.map(memberRow)) : "");
  return out;
}
function memberRow(m) {
  const open = memberOpen === m.key, notes = [!m.me && isIn(m) && crew.reachable.includes(m.key) && tr("Adresse Tor connue"), crew.view.successor?.key === m.key && tr("successeur")].filter(Boolean).join(" · ");
  const role = el("span", "role " + (m.role ?? m.status), m.role ? ROLES[m.role] : m.status === "excluded" ? tr("Exclu") : tr("Parti"));
  role.title = m.role ? ROLE_NOTES[m.role] : "";
  const line = el("button", "one", memberFace(m), el("div", "words", el("div", "row", handle(m), m.me ? el("span", "now", tr("toi")) : ""), notes && el("small", "", notes)), role, icon("chevron", 10));
  line.setAttribute("aria-expanded", open);
  line.onclick = () => { memberOpen = open ? null : m.key; nickname = null; drawPanel(); };
  const groups = memberMenu(m), more = groups.length ? tool("more", tr("Plus d'actions"), () => { const r = more.getBoundingClientRect(); menu(r.left, r.bottom + 4, groups, [ROLES[m.role], tagged(m.name, m.fingerprint)]); }, 15) : "";
  return el("div", ["member", open && "open", isIn(m) ? "" : "faded"].filter(Boolean).join(" "), el("div", "row", line, more), open ? unfoldedMember(m) : "");
}
function unfoldedMember(m) {
  const long = el("code", "", printOf(m.key));
  if (!m.me) return el("div", "under", long, hintLine(tr("Pour être sûr que c'est la bonne personne, comparez de vive voix ses 4 caractères. Sa clé n'est valable que dans ce projet.")));
  const box = titleBox(tr("Ton pseudo")), ok = el("button", "button", tr("Changer")), f = el("form", "row", box, el("code", "", "#" + m.fingerprint), ok);
  const check = () => { ok.disabled = !box.value.trim() || box.value.trim() === m.name; };
  box.maxLength = 32;
  box.value = nickname ?? m.name;
  box.dataset.keep = "nickname";
  box.oninput = () => { nickname = box.value; check(); };
  check();
  f.onsubmit = async e => {
    e.preventDefault();
    const name = box.value.trim(), inv = current;
    if (ok.disabled) return;
    ok.disabled = true;
    try {
      await pending;
      // the account's own name: this project follows it again
      await invoke("set_name_here", { inv, name: name === account.name ? "" : name });
      nickname = null;
      await refresh(inv);
    } catch (x) { toast(wrong(x)); check(); }
  };
  return el("div", "under", long, isIn(m) ? f : "", hintLine(tr("Ce pseudo ne change que dans ce projet. S'il est différent de celui de ton compte, ta photo n'y est pas partagée.")));
}
function memberMenu(m) {
  const v = crew.view, own = v.my_role === "owner", who = tagged(m.name, m.fingerprint);
  if (m.me || !isIn(m) || m.role === "owner") return [];
  const below = atLeast(v.my_role, "admin") && !atLeast(m.role, "admin"), roles = own ? ["reader", "writer", "admin"] : below ? ["reader", "writer"] : [], groups = [];
  const role = r => ["person", tr("Passer %@", roleSaid(r)), () => decide({ op: "set_role", key: m.key, role: r })];
  if (roles.length) groups.push(roles.filter(r => r !== m.role).map(role));
  if (own) groups.push([v.successor?.key === m.key ? ["person", tr("Ne plus être successeur"), () => decide({ op: "set_successor", key: null, days: 90 })]
    : ["person.plus", tr("Désigner comme successeur"), () => chooseDelay(m)],
  ["share", tr("Transmettre le projet…"), async () => { if (await ask(tr("Transmettre le projet à %@ ?", who), tr("%@ devient propriétaire. Tu restes admin ; seul le nouveau propriétaire pourra te rendre le projet.", who), tr("Transmettre"), "danger")) decide({ op: "transfer", key: m.key }); }]]);
  if (own || below) groups.push([["exit", tr("Exclure %@…", who), async () => {
    const two = v.two_admins && !own && atLeast(m.role, "writer");
    if (await ask(tr("Exclure %@ ?", who), two ? tr("Un second admin devra l'accepter. %@ garde ce qu'il a déjà reçu, mais ne recevra plus rien et ce qu'il écrira sera refusé.", who) : tr("%@ garde ce qu'il a déjà reçu, mais ne recevra plus rien et ce qu'il écrira sera refusé.", who), tr("Exclure"), "danger")) decide({ op: "exclude", key: m.key });
  }, { danger: true }]]);
  return groups;
}
/** How long without news before the successor may claim. */
function chooseDelay(m) {
  const d = sheet("small", () => {}, el("h2", "", tr("Désigner comme successeur")), el("p", "soft", tagged(m.name, m.fingerprint)),
    el("div", "delays", ...[30, 90, 180, 365].map(n => action(tr("après %lld jours sans nouvelles de toi", n), "wide", () => { d.close(); decide({ op: "set_successor", key: m.key, days: n }); }))), buttons(action(tr("Annuler"), "", () => d.close())));
}

// ── Invitations ──
function linksTab() {
  const now = crew.links.filter(liveLink), old = crew.links.filter(l => !liveLink(l));
  return [now.length ? inFrame(...now.map(linkRow)) : el("p", "soft", mayInvite() ? tr("Aucun lien en cours. Un lien laisse entrer une ou plusieurs personnes, avec le rôle que tu choisis.") : tr("Seuls les admins peuvent inviter dans ce projet.")),
    ...old.length ? [foldLine(tr("%lld liens terminés", old.length), oldLinks, () => { oldLinks = !oldLinks; drawPanel(); }), oldLinks ? inFrame(...old.map(linkRow)) : ""] : []];
}
function linkRow(l) {
  const state_ = l.revoked ? tr("révoqué") : l.locked ? tr("bloqué après trop de mots de passe faux") : l.uses >= l.max_uses ? tr("plus de place") : new Date(l.expires) < Date.now() ? tr("expiré le %@", onDay(l.expires)) : tr("jusqu'au %@", onDay(l.expires));
  const name = el("strong", "", l.name), kinds = [l.has_password && ["key", tr("mot de passe")], l.waiting_room && ["clock", tr("salle d'attente")]].filter(Boolean), acts = [];
  name.dir = "auto";
  if (mayInvite() && !l.revoked) {
    if (l.locked) { const b = action(tr("Débloquer"), "", () => decide({ op: "unlock_link", id: l.id })); b.title = tr("Trop de mots de passe faux : le lien s'est bloqué. Débloque-le si c'était bien la bonne personne."); acts.push(b); }
    if (l.valid && l.code) { const b = copying(tr("Copier"), l.code); b.title = tr("Copie le lien d'invitation, à envoyer par un canal sûr"); acts.push(b); }
    if (liveLink(l)) acts.push(action(tr("Révoquer"), "danger", async () => { if (await ask(tr("Révoquer « %@ » ?", l.name), tr("Personne ne pourra plus entrer par ce lien. Ceux qui sont déjà entrés restent membres."), tr("Révoquer"), "danger")) decide({ op: "revoke_link", id: l.id }); }));
  }
  return el("div", liveLink(l) ? "one" : "one faded", el("span", l.locked ? "portrait shut" : "portrait mine_", icon(l.locked ? "lock" : "link", 14)), el("div", "words", name, el("small", l.locked ? "red" : "", tr("%@ · %lld/%lld utilisés · %@", ROLES[l.role], l.uses, l.max_uses, state_)),
    kinds.length ? el("div", "row kinds", ...kinds.map(([s, t]) => el("small", "", icon(s, 10), t))) : ""), ...acts);
}
/** Copies a text, and says so for a moment. */
function copying(label, text, name = "") {
  const b = action(label, name, () => {
    const t = el("textarea", "unseen");
    t.value = text;
    // inside a window, or the page behind it would not take the focus
    (b.closest("dialog") ?? document.body).append(t);
    t.select();
    const ok = document.execCommand("copy");
    t.remove();
    b.focus({ focusVisible: false });
    if (ok) { b.textContent = tr("Copié"); setTimeout(() => { b.textContent = label; }, 1500); }
  });
  return b;
}
function newLink() {
  const inv = current, roles = crew.view.my_role === "owner" ? ["reader", "writer", "admin"] : ["reader", "writer"], o = { role: "writer" };
  const name = titleBox(tr("Invitation")), password = el("input"), error = el("p", "wrong"), go = el("button", "button main", tr("Créer le lien")), cancel = action(tr("Annuler"), "", () => d.close()), title = el("h2", "", tr("Nouveau lien d'invitation"));
  const about = el("small", "hint", ""), pick_ = el("div", "pair", ...roles.map(r => { const b = action(ROLES[r], "", () => { o.role = r; choose_(); }); b.dataset.role = r; return b; }));
  const choose_ = () => { for (const b of pick_.children) { b.classList.toggle("on", b.dataset.role === o.role); b.setAttribute("aria-pressed", b.dataset.role === o.role); } about.textContent = ROLE_NOTES[o.role]; };
  const many = (value, most, text) => {
    const said = el("span", ""), i = { n: value }, set = n => { i.n = Math.max(1, Math.min(most, n)); said.textContent = text(i.n); less.disabled = i.n === 1; more.disabled = i.n === most; };
    const less = tool("minus", tr("Moins"), () => set(i.n - 1), 11), more = tool("plus", tr("Plus"), () => set(i.n + 1), 11);
    i.row = el("div", "row count_", said, less, more);
    set(value);
    return i;
  };
  const uses = many(1, 50, n => tr("%lld personnes", n)), days = many(7, 90, n => tr("%lld jours", n));
  const option = (title, detail, act) => { const i = el("input", "switch"); i.type = "checkbox"; i.setAttribute("role", "switch"); i.setAttribute("aria-label", title); i.onchange = act; return { i, row: el("label", "row option_", el("div", "words", el("span", "", title), el("small", "hint", detail)), i) }; };
  const room = option(tr("Salle d'attente"), tr("Chaque personne attend que tu la laisses entrer."), () => {}), locked = option(tr("Mot de passe"), tr("À donner par un autre canal que le lien. 5 essais faux bloquent le lien."), () => { password.hidden = !locked.i.checked; check(); if (locked.i.checked) password.focus(); });
  let working = false;
  const check = () => { go.disabled = working || locked.i.checked && [...password.value].length < 4; };
  name.value = tr("Invitation");
  name.maxLength = 60;
  Object.assign(password, { type: "password", placeholder: tr("Mot de passe du lien"), autocomplete: "off", hidden: true, oninput: check });
  password.setAttribute("aria-label", password.placeholder);
  error.setAttribute("role", "alert");
  choose_();
  const f = el("form", "", el("label", "field_", tr("Nom du lien (pour toi)"), name), el("div", "field_", tr("Rôle donné"), pick_, about), el("div", "row", uses.row, days.row), room.row, locked.row, password,
    net?.enabled ? "" : el("small", "amber", tr("La synchronisation par Tor sera activée : le lien ne marche que pendant que Hush est ouvert.")), error, buttons(cancel, go));
  f.onsubmit = async e => {
    e.preventDefault();
    if (go.disabled) return;
    working = f.inert = true;
    check();
    error.textContent = "";
    try {
      await pending;
      const l = await invoke("create_link", { inv, options: { name: name.value.trim() || tr("Invitation"), role: o.role, max_uses: uses.n, days: days.n, password: locked.i.checked ? password.value : null, waiting_room: room.i.checked } });
      if (current === inv) { crewTab = "links"; readCrew(); }
      tick();
      ready(l);
    } catch (x) { error.textContent = wrong(x); } finally { working = f.inert = false; check(); }
  };
  function ready(l) {
    password.value = "";
    title.textContent = tr("Lien prêt");
    const copy = copying(tr("Copier le lien"), l.code, "main");
    f.replaceWith(el("div", "ready", el("code", "", l.code), el("p", "soft", [tr("%@ · %lld personnes · jusqu'au %@", ROLES[l.role], l.max_uses, onDay(l.expires, "long")), l.has_password && tr("mot de passe"), l.waiting_room && tr("salle d'attente")].filter(Boolean).join(" · ")),
      el("p", "soft", l.has_password ? tr("Envoie-le par un canal sûr (Signal, en main propre), et le mot de passe par un autre. Il ne marche que pendant que Hush est ouvert ici. Tu peux le révoquer à tout moment depuis « Membres ».") : tr("Envoie-le par un canal sûr (Signal, en main propre). Il ne marche que pendant que Hush est ouvert ici. Tu peux le révoquer à tout moment depuis « Membres ».")),
      buttons(action(tr("Fermer"), "", () => d.close()), copy)));
    copy.focus({ focusVisible: false });
  }
  const d = sheet("small new-link", () => { password.value = ""; }, title, f);
  name.select();
}

// ── Rules and decisions ──
function rulesTab() {
  const v = crew.view, own = v.my_role === "owner", s = v.successor, row = (symbol, title, detail, act, last) => el("div", "row_", icon(symbol, 16), el("div", "words", el("strong", "", title), el("small", "", detail), last && el("small", "hint", last)), act);
  const two = el("input", "switch");
  Object.assign(two, { type: "checkbox", checked: v.two_admins, disabled: !own, title: own ? "" : tr("Seul le propriétaire change cette règle") });
  two.setAttribute("role", "switch");
  two.setAttribute("aria-label", tr("Deux admins pour exclure"));
  two.onchange = () => { two.disabled = true; decide({ op: "set_two_admins", on: two.checked }); };
  const next = own && s ? action(tr("Retirer"), "", () => decide({ op: "set_successor", key: null, days: 90 })) : s && s.key === v.my_key && !v.claim ? action(tr("Réclamer le projet…"), "", async () => {
    if (await ask(tr("Réclamer le projet ?"), tr("Si le propriétaire ne donne pas de nouvelles dans les 7 jours, le projet sera à toi. S'il répond, rien ne change."), tr("Réclamer"))) decide({ op: "claim" });
  }) : "";
  return [inFrame(row("person.2", tr("Deux admins pour exclure"), tr("Un admin seul ne peut plus exclure un rédacteur : un second admin, ou le propriétaire, doit être d'accord."), two),
    row("person.plus", tr("Successeur"), s ? tr("%@ pourra réclamer le projet après %lld jours sans nouvelles du propriétaire. Le propriétaire a encore 7 jours pour répondre.", tagged(s.name, printOf(s.key)), s.days) : own ? tr("Personne. Si tu disparais, le projet reste sans propriétaire : désigne un successeur depuis le menu d'un membre.") : tr("Aucun successeur désigné."), next, v.last_owner && tr("Dernière nouvelle du propriétaire : %@", onDay(v.last_owner)))),
  v.my_role && !own && !v.open ? inFrame(row("exit", tr("Quitter le projet"), tr("Ta copie reste sur cet ordinateur, en lecture. Elle ne sera plus synchronisée."), action(tr("Quitter…"), "danger", async () => {
    if (await ask(tr("Quitter le projet ?"), tr("Tu ne recevras plus rien et ne pourras plus écrire. Pour revenir, il faudra une nouvelle invitation."), tr("Quitter"), "danger")) decide({ op: "leave" });
  }))) : ""];
}
function decided(a) {
  const who = k => k ? memberName(k) : "?";
  const say = {
    genesis: () => tr("crée le projet"), admit: () => tr("fait entrer %@ comme %@", a.name ? tagged(a.name, printOf(a.key)) : who(a.key), a.role ? roleSaid(a.role) : tr("membre")), set_role: () => tr("fait passer %@ %@", who(a.key), roleSaid(a.role)),
    exclude: () => tr("exclut %@", who(a.key)), approve: () => tr("accepte une exclusion"), leave: () => tr("quitte le projet"), transfer: () => tr("transmet le projet à %@", who(a.key)), policy: () => a.two_admins ? tr("exige deux admins pour exclure") : tr("n'exige plus deux admins pour exclure"),
    successor: () => a.key ? tr("désigne %@ comme successeur (%lld jours)", who(a.key), a.days) : tr("retire le successeur"), alive: () => tr("est toujours là"), claim: () => tr("réclame le projet"), rekey: () => tr("passe à une clé propre à ce projet"),
  }[a.op];
  return say ? say() : a.op;
}
function decisionsTab() {
  const all = crew.decisions, badge = { pending: ["amber", tr("attend un second admin")], waiting: ["", tr("attend une décision précédente")], rejected: ["red", tr("refusée")] };
  return [inFrame(...(everyDecision ? all : all.slice(0, 10)).map(d => {
    const [name, text] = badge[d.state] ?? [], what = el("span", "words", el("b", "", tagged(d.signer_name, printOf(d.signer))), " ", decided(d.act)), at = el("time", "", new Intl.DateTimeFormat(lang, { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" }).format(new Date(d.date))), e = el("div", d.state === "rejected" ? "decision no" : "decision", what, text ? el("small", name, text) : "", at);
    at.title = day(d.date, "long");
    e.title = tr("Décision %@, signée par %@", d.id.slice(0, 12), printOf(d.signer).slice(0, 4));
    return e;
  })), all.length > 10 ? action(everyDecision ? tr("Moins") : tr("Tout voir (%lld)", all.length), "plain", () => { everyDecision = !everyDecision; drawPanel(); }) : "",
  hintLine(tr("Chaque décision est signée et part avec le projet : tous les membres rejouent les mêmes règles et arrivent aux mêmes rôles. Une décision prise sans en avoir le droit est refusée partout."))];
}
