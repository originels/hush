// Sync with the other members through Tor: when it runs, where it stands, its panel, and the changes sent by hand
// (VaultStore.swift, TorPanel.swift, TorViews.swift and ChangesList.swift, on the Mac).

/** What the core last said of Tor; how each project's last round went; when one last worked. */
let net = null, rounds = new Map(), syncing = false, sending = false, lastSync = 0, lastAuto = 0, lastTry = 0;
/** Grows when a vault closes: what was asked before then is not listened to. */
let era = 0, ticking = false;
/** `manual`: this project's changes are sent and taken in by hand. */
let hand = null;
const byHandNow = () => hand?.manual ? hand : null;
const colon = (a, b) => a + (lang === "fr" ? " : " : ": ") + b;

// ── When it runs ──
/** Tor is on by itself, unless the user turned it off; without a network it waits, and the choice stays. */
async function tick() {
  if (!vault || ticking) return;
  ticking = true;
  const mine = era, was = net?.tor.state;
  try {
    const now = await invoke("sync_info", { inv: current });
    if (mine !== era) return;
    net = now;
    if (!navigator.onLine) {
      if (now.tor.state !== "off") await invoke("tor", { way: "pause" });
    } else if (!now.chosen) {
      // an account signs what is sent: Tor waits for there to be one
      if (account) await invoke("tor", { way: "on" });
    } else if (now.enabled && (now.tor.state === "off" || now.tor.state === "failed" && Date.now() - lastTry > 60000)) {
      lastTry = Date.now();
      await invoke("tor", { way: "resume" });
    }
    if (mine !== era) return;
    const got = now.events.map(e => e.received).filter(r => r && r.outcome !== "up_to_date");
    if (got.length) news(got.map(r => colon(r.title, came(r))).join("\n"));
    // someone came by: a new member, a new address, new cards
    if (now.events.some(e => !e.error)) { lastSync = Date.now(); reloadAll(); } else if (now.door) atDoor(now.door);
    if (now.tor.state === "online" && !syncing && (was !== "online" || Date.now() - lastAuto > 300000)) syncNow(null, true);
  } catch { /* locked meanwhile */ } finally { ticking = false; }
  if (mine === era) drawNet();
}
setInterval(tick, 3000);
addEventListener("online", tick);
addEventListener("offline", tick);
function forgetNet() {
  era++;
  net = null;
  rounds = new Map();
  syncing = sending = false;
  lastSync = lastAuto = lastTry = 0;
  $("news").hidden = true;
}
/** What the vault holds may have changed under the screen. */
async function reloadAll() {
  const mine = era, now = await invoke("projects").catch(() => null);
  if (!now || mine !== era) return;
  // not under a name being typed, or an open menu
  if (current || starting || $("menu")) { vault = now; shelf = now.projects; } else home(now, true);
  if (current) await refresh(current);
}

/** Asks the members who can be reached: for one project, or for all of them. `quiet`: says only what came. */
async function syncNow(only, quiet) {
  if (syncing || !vault) return;
  if (!net?.enabled) { if (!quiet) news(tr("Active la synchronisation par Tor dans les réglages du coffre.")); return; }
  const mine = era, lines = [];
  let reached = 0;
  syncing = true;
  lastAuto = Date.now();
  drawNet();
  try {
    const all = shelf.map(p => p.uuid);
    if (!only) for (const k of rounds.keys()) if (!all.includes(k)) rounds.delete(k);
    for (const inv of only ? [only] : all) {
      const got = await invoke("sync", { inv }).catch(() => null);
      if (mine !== era) return;
      if (!got) { rounds.set(inv, { reached: 0, missed: 1 }); continue; }
      const missed = got.filter(r => r.error).length;
      rounds.set(inv, { reached: got.length - missed, missed });
      reached += got.length - missed;
      for (const r of got) {
        if (r.error) { if (!quiet) lines.push(colon(r.name, wrong(r.error))); }
        else if (r.received && r.received.outcome !== "up_to_date") lines.push(tr("%@ : %@, avec %@", r.received.title, came(r.received), r.name));
      }
    }
    if (reached) lastSync = Date.now();
  } finally { if (mine === era) syncing = false; }
  if (lines.length) news(lines.join("\n")); else if (!quiet) news(reached ? tr("Tout est à jour.") : tr("Aucun autre membre joignable par Tor pour l'instant."));
  await reloadAll();
  if (mine === era) drawNet();
}
/** What a sync brought, at the bottom of the window for a few seconds. */
let newsEnd;
function news(text) {
  const e = $("news"), said = el("span", "", text);
  said.dir = "auto";
  clearTimeout(newsEnd);
  e.replaceChildren(icon("sync", 13), said, tool("close", tr("Fermer"), () => { e.hidden = true; }, 10));
  e.hidden = false;
  newsEnd = setTimeout(() => { e.hidden = true; }, 10000);
}
async function setTor(on) {
  // turning it on makes an address, from the account's key
  if (on && !await signed().catch(e => { toast(wrong(e)); return false; }) && !account) return;
  try { await invoke("tor", { way: on ? "on" : "off" }); } catch (e) { toast(wrong(e)); }
  await tick();
}

// ── Where it stands ──
const since = t => ago(new Date(t).toISOString());
function netPhase() {
  if (!net) return "connecting";
  if (net.chosen ? !net.enabled : !account) return "off";
  if (!navigator.onLine) return "nowhere";
  if (net.tor.state === "failed") return "failed";
  if (net.tor.state !== "online") return "connecting";
  if (syncing) return "syncing";
  const all = [...rounds.values()];
  // before the first round ends, nothing is known
  if (!all.length && shelf.length || all.some(r => r.missed)) return "waiting";
  return all.some(r => r.reached) ? "done" : "alone";
}
const netTitle = p => ["off", "nowhere", "failed"].includes(p) ? tr("Hors ligne") : ["done", "alone"].includes(p) ? tr("Synchronisé") : tr("Synchronisation");
const netNote = p => p === "nowhere" ? tr("pas de réseau") : p === "failed" ? tr("Tor injoignable") : !["off", "connecting"].includes(p) && net?.latency != null ? `${net.latency.toLocaleString(lang)} ms` : "";
const netDetail = p => ({
  off: () => tr("Rien n'est partagé avec les autres membres."),
  nowhere: () => tr("Pas de réseau. La synchronisation reprend dès qu'il revient."),
  connecting: () => tr("Connexion au réseau Tor…"),
  syncing: () => tr("Échange avec les autres membres…"),
  done: () => tr("À jour, %@.", since(lastSync)),
  waiting: () => lastSync ? tr("Des membres n'ont pas répondu. Dernière synchro %@.", since(lastSync)) : tr("En ligne, en attente des autres membres."),
  alone: () => tr("Personne d'autre à synchroniser pour l'instant."),
  failed: () => tr("Connexion impossible : Tor ne répond pas. Nouvel essai dans une minute."),
})[p]();
const netTone = p => ["off", "nowhere", "failed"].includes(p) ? "" : ["done", "alone"].includes(p) ? "linked" : "busy";
/** A small onion, for Tor: drawn here, as the Tor Project's logo is their trademark. */
function onion(size, p) {
  const s = svg("svg", { class: "onion " + netTone(p), width: size, height: size, viewBox: "0 0 100 100", "aria-hidden": "true" });
  s.append(svg("path", { d: "M50 20C62 32 90 40 90 62S72 96 50 96 10 84 10 62 38 32 50 20zQ52 8 66 3M50 20Q47 10 38 5" }),
    svg("path", { opacity: 0.75, d: "M50 34C88.400 50 74 90 50 94M50 34C11.600 50 26 90 50 94M50 50C66 66 60 90 50 94M50 50C34 66 40 90 50 94" }));
  return s;
}

let shownNet = "";
/** The bar and the open panel, only when what they say of it has changed: they are read every 3 seconds. */
function drawNet() {
  if (!current) return;
  const p = netPhase(), now = JSON.stringify([current, p, netNote(p), netDetail(p), sending, net?.enabled, net?.tor.state, net?.routes?.map(r => [r.at, r.hops.length])]);
  if (now === shownNet) return;
  shownNet = now;
  drawSide();
  if (["tor", "members", "history"].includes(panel)) drawPanel();
}

// ── Its panel ──
function torPanel() {
  const p = netPhase(), note = el("small", "", netNote(p)), on = p === "off", track = el("div", "track " + p, el("i", ""));
  note.title = tr("Le temps d'un aller-retour à travers trois relais Tor");
  const act = action(on ? tr("Activer") : tr("Désactiver"), "wide", async () => { act.disabled = true; await setTor(on); act.disabled = false; });
  act.title = on ? tr("Reprend la synchronisation par Tor avec les autres membres") : tr("Coupe Tor et la synchronisation : plus rien n'est partagé avec les autres membres");
  const tone = netTone(p);
  if (tone) track.classList.add(tone);
  return [el("section", "", el("div", "row", onion(18, p), el("strong", "", netTitle(p)), el("span", "gap"), note), track, el("p", "soft", netDetail(p)), act), el("hr"),
    el("section", "", ...manualSwitch()), el("hr"), el("section", "list", el("strong", "", tr("Le chemin par Tor")), ...routes_())];
}
function manualSwitch() {
  const on = !!byHandNow(), set = async to => {
    if (to === on) return;
    // what was kept here is about to leave
    if (!to && (hand.pending || hand.to_send.length) && !await ask(tr("Repasser en automatique ?"), tr("Tes brouillons et ce que tu n'as pas encore envoyé partiront chez les autres membres."), tr("Repasser en automatique"))) return;
    const inv = current;
    if (await byHand({ op: "set", on: to }) && !to) syncNow(inv, true);
  };
  const both = [[false, tr("Automatique")], [true, tr("Manuel")]].map(([v, t]) => { const b = action(t, v === on ? "on" : "", () => set(v)); b.setAttribute("aria-pressed", v === on); return b; });
  return [el("strong", "", tr("Synchroniser ce projet")), el("div", "pair", ...both), el("p", "soft", on ? tr("Tu valides, tu envoies et tu récupères depuis « Historique ». Tes brouillons restent chez toi.") : tr("Tes changements partent et arrivent tout seuls."))];
}
const country = code => { try { return new Intl.DisplayNames(lang, { type: "region" }).of(code.toUpperCase()); } catch { return code; } };
const flagOf = code => /^[a-z]{2}$/i.test(code ?? "") ? String.fromCodePoint(...[...code.toUpperCase()].map(c => 127397 + c.charCodeAt())) : "🌐";
function routes_() {
  const stop = (name, title, role) => { const t = el("strong", "", title); t.dir = "auto"; return el("div", "stop " + name, el("div", "words", t, el("small", "", role))); };
  const all = (net?.routes ?? []).map(r => {
    const known = r.peer && r.peer !== "invitation" ? r.peer : null, who = known ?? (r.peer ? tr("un membre (invitation)") : tr("un membre")), when = since(r.at * 1000);
    return el("div", "route", el("h4", "", r.outgoing ? tr("Vers %@ · %@", who, when) : tr("%@ est venu · %@", who[0].toLocaleUpperCase(lang) + who.slice(1), when)),
      stop("me", tr("Toi"), tr("cet ordinateur")),
      ...r.hops.map((h, n) => stop("relay", `${flagOf(h.country)} ${h.nickname}`, [n ? n === r.hops.length - 1 ? tr("point de rendez-vous") : tr("relais") : tr("garde, l'entrée dans Tor"), h.country && country(h.country)].filter(Boolean).join(" · "))),
      stop("veiled", tr("3 relais cachés"), tr("choisis par l'autre membre")), stop("them", known ?? tr("l'autre membre"), tr("son coffre .onion")));
  });
  return [...all.length ? all : [el("p", "soft", net?.tor.state === "online" ? tr("Aucune connexion pour l'instant. Le chemin apparaît à la première synchronisation avec un autre membre.") : tr("Tor n'est pas connecté."))],
    el("small", "", tr("Chaque relais ne connaît que le précédent et le suivant. Ton côté s'arrête au point de rendez-vous ; l'autre membre y arrive par trois relais à lui, que personne ne voit. Tor change de chemin régulièrement."))];
}

// ── By hand: take in, validate, send ──
/** After the changes under way. Gives the project as it is then, or null. */
function byHand(what) {
  const inv = current, run = pending.then(async () => {
    try {
      const d = await invoke("manual", { inv, what });
      if (current !== inv) return null;
      forgetSteps();
      taken(d);
      settle(d);
      return d;
    } catch (e) {
      if (current === inv) { toast(e?.code === "refused" ? NOT_YOURS : wrong(e)); refresh(inv); }
      return null;
    }
  });
  pending = run;
  return run;
}
async function sendAll() {
  if (sending) return;
  const inv = current, mine = era;
  sending = true;
  drawNet();
  try {
    if (!await byHand({ op: "publish" })) return;
    // a round under way may have left with the version before
    while (syncing && mine === era) await new Promise(r => setTimeout(r, 200));
    if (mine !== era) return;
    rounds.delete(inv);
    await syncNow(inv, true);
    if (mine !== era) return;
    const r = rounds.get(inv);
    news(!r?.reached ? tr("Prêt à partir. Personne n'est joignable : ça partira dès qu'un membre se connecte.") : r.missed ? tr("Envoyé. Les membres absents l'auront à leur prochaine connexion.") : tr("Envoyé à tous les membres."));
  } finally { if (mine === era) { sending = false; drawNet(); } }
}
/** What is being written, kept while the panel is drawn again. */
let saying = "";
function changesList() {
  const m = byHandNow(), hint = t => el("p", "soft", t), wide = (t, main, act) => action(t, main ? "wide main" : "wide", act);
  const part = (symbol, title, n, ...inside) => el("section", "", el("div", "row", icon(symbol, 13), el("strong", "", title), el("span", "gap"), n ? el("small", "", n.toLocaleString(lang)) : ""), ...inside);
  const line = (v, by) => { const t = el("span", "what", whatWasDone(v)); t.dir = "auto"; return el("div", "sent", by ? signer(v) : "", t, el("small", "", new Intl.DateTimeFormat(lang, { timeStyle: "short" }).format(new Date(v.date)))); };
  const any = d => d.added.length + d.removed.length + d.changed.length + d.links_added.length + d.links_removed.length;
  const search = wide(syncing ? tr("Recherche…") : tr("Chercher les nouveautés"), false, () => syncNow(current)), box = el("input"), ok = wide(tr("Valider"), true, () => {}), f = el("form", "", box, ok);
  search.disabled = syncing;
  Object.assign(box, { placeholder: tr("Ce que tu as changé"), value: saying, maxLength: 200, autocomplete: "off", dir: "auto" });
  box.setAttribute("aria-label", box.placeholder);
  box.dataset.keep = "saying";
  ok.type = "submit";
  ok.onclick = null;
  ok.disabled = !saying.trim();
  box.oninput = () => { saying = box.value; ok.disabled = !saying.trim(); };
  f.onsubmit = async e => {
    e.preventDefault();
    if (!saying.trim()) return;
    ok.disabled = true;
    const said = saying;
    // kept if it was refused
    saying = "";
    if (!await byHand({ op: "validate", message: said })) { saying = said; if (panel === "history") drawPanel(); }
  };
  const take = wide(tr("Récupérer les changements"), true, async () => {
    take.disabled = true;
    const d = await byHand({ op: "accept" });
    if (d?.came) news(tr("Récupéré, avec des conflits à trancher : %lld", d.came));
  });
  return [
    part("fetch", tr("À récupérer"), sum(m.incoming, i => i.versions.length), ...m.incoming.length ? [el("div", "some", ...m.incoming.flatMap(i => [...i.versions.map(v => line(v, true)), ...differences(i.diff), i.conflicts ? el("p", "amber", tr("Conflits à trancher ensuite : %lld", i.conflicts)) : ""])), take] : [hint(tr("Rien de nouveau chez les autres membres.")), search]),
    ...writable ? [el("hr"),
      part("pencil", tr("Tes brouillons"), m.pending, ...m.pending ? [el("div", "some", ...any(m.drafts) ? differences(m.drafts) : [], m.info_changed ? hint(tr("Titre, résumé ou étiquettes modifiés")) : "", m.board_changed ? hint(tr("Cartes déplacées ou dessins modifiés")) : ""), f] : [hint(tr("Aucun changement depuis ta dernière validation."))]), el("hr"),
      part("send", tr("À envoyer"), m.to_send.length, ...sending ? [hint(tr("Envoi…"))] : m.to_send.length ? [el("div", "some", ...m.to_send.map(v => line(v))), wide(tr("Envoyer"), true, sendAll)] : [hint(tr("Les autres ont tout ce que tu as validé, ou l'auront dès qu'ils se connectent."))])] : [],
  ];
}

// ── Coming in with an invitation ──
/** Under the box for a file, in « Add a project ». `lone`: hides that box while it works. */
function invitation(d, lone) {
  const code = el("input"), password = el("input"), locked = el("input"), told = el("p", ""), go = el("button", "button main", tr("Rejoindre")), error = el("p", "wrong");
  let working = false, met = false;
  Object.assign(code, { placeholder: "hush:…", autocomplete: "off", spellcheck: false, dir: "ltr" });
  code.setAttribute("aria-label", tr("Invitation"));
  Object.assign(password, { type: "password", placeholder: tr("Mot de passe du lien"), autocomplete: "off", hidden: true });
  password.setAttribute("aria-label", password.placeholder);
  locked.type = "checkbox";
  locked.onchange = () => { password.hidden = !locked.checked; if (locked.checked) password.focus(); };
  told.setAttribute("role", "status");
  error.setAttribute("role", "alert");
  const check = () => { go.disabled = working || !/hush:/i.test(code.value); };
  code.oninput = check;
  check();
  const f = el("form", "", heading(tr("Ou avec une invitation")), el("p", "soft", tr("Colle l'invitation qu'un membre t'a envoyée. Elle commence par « hush: ».")), code,
    el("label", "tick", locked, el("span", "", tr("Ce lien a un mot de passe"))), password, told, error, el("small", "soft", tr("La synchronisation par Tor sera activée pour ce coffre.")), buttons(go));
  f.onsubmit = async e => {
    e.preventDefault();
    if (go.disabled || !await mayWrite()) return;
    const mine = era;
    working = f.inert = true;
    lone(true);
    check();
    error.textContent = "";
    told.className = "soft";
    told.textContent = tr("Connexion par Tor… (jusqu'à une minute)");
    try {
      const r = await invoke("join", { code: code.value.trim(), password: locked.checked && password.value ? password.value : null });
      if (mine !== era) return;
      if (r) { rounds.set(r.investigation, { reached: 1, missed: 0 }); lastSync = Date.now(); }
      await reloadAll();
      tick();
      told.textContent = "";
      if (!r) error.textContent = tr("L'autre coffre n'a rien envoyé.");
      else if (d().isConnected) {
        code.value = password.value = "";
        const open = action(tr("Ouvrir"), "main", () => { d().close(); project({ uuid: r.investigation, title: r.title }); });
        f.replaceWith(el("div", "joined", el("strong", "", r.title), el("p", "soft", came(r)), buttons(open)));
        open.focus({ focusVisible: false });
      } else news(colon(r.title, came(r)));
    } catch (x) {
      told.textContent = "";
      met = x?.code === "waiting" || met;
      if (x?.code === "waiting") {
        // the same link again, once someone has opened the door
        told.className = "amber";
        told.textContent = tr("%@ Donne-lui tes 4 caractères pour qu'il te reconnaisse, puis réessaie.", wrong(x));
        code.readOnly = true;
        go.textContent = tr("Réessayer");
      } else error.textContent = wrong(x);
    } finally {
      working = f.inert = false;
      if (!met && f.isConnected) lone(false);
      check();
    }
  };
  return f;
}
