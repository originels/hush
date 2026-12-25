// The versions of a project, and what a merge leaves to choose (HistoryPanel.swift, OtherPages.swift and
// ConflictViews.swift, on the Mac).

let versions = 0, marks_ = {}, clashes = [];
/** The versions as last read; `at`: the state of the project they go up to. */
let past = { at: null, inv: null, list: [] }, unfolded = null, compared = new Map(), pastTab = "changes";
const day = (d, dateStyle = "medium") => new Intl.DateTimeFormat(lang, { dateStyle, timeStyle: "short" }).format(new Date(d));
/** Who made a version: their picture, then « Moi » for one's own, the name for the others. Only a signature that
 *  checks out counts: anyone can write any name. */
function signer(v) {
  const key = v.trust === "verified" ? v.signer : null, mine = !!key && key === me?.key, member = key && crew?.view.members.find(m => m.key === key);
  const name = v.fingerprint ? handle({ name: v.author, fingerprint: v.fingerprint }) : el("bdi", "", v.author);
  const e = el("span", "signer", mine ? portrait(16) : memberFace({ key, name: v.author, photo: member?.photo }), mine ? el("b", "", tr("Moi")) : name);
  e.title = v.fingerprint ? tagged(v.author, v.fingerprint) : v.author;
  return e;
}

// ── What a version did, in one line ──
const DID = {
  create: tr("Création"), add: tr("Ajout"), edit: tr("Modification"), delete: tr("Corbeille"), trash: tr("Corbeille"), undelete: tr("Récupération"), restore_item: tr("Récupération"), link: tr("Lien"), unlink: tr("Lien retiré"),
  move: tr("Déplacement"), draw: tr("Dessin"), relabel: tr("Flèche renommée"), reverse: tr("Flèche inversée"), rename: tr("Renommage"), merge: tr("Fusion"), fork: tr("Copie créée"), merge_copy: tr("Fusion de la copie"),
  resolve: tr("Conflit tranché"), member: tr("Membres"), join: tr("Membres"), status: tr("Titre, résumé ou étiquettes modifiés"), summary: tr("Titre, résumé ou étiquettes modifiés"), tags: tr("Titre, résumé ou étiquettes modifiés"),
};
function whatWasDone(v) {
  // the core writes these in French
  const back = v.kind === "restore" && v.message.match(/^restauration de (\w+)$/), met = v.kind === "merge" && v.message.match(/^fusion avec (.+)$/);
  if (back) return tr("Retour à la version %@", back[1].slice(0, 7));
  if (met) return tr("Fusion avec %@", met[1]);
  if (v.message && !(v.kind === "merge" && v.message === "membres")) return v.message;
  const all = [...new Set(v.actions.map(a => {
    const verb = DID[a.op] ?? a.op, name = ["resolve", "status", "merge"].includes(a.op) ? "" : a.detail;
    return name ? `${verb} · ${name}` : verb;
  }))];
  return all.slice(0, 3).join(", ") + (all.length > 3 ? ` +${all.length - 3}` : "");
}
function trust(v) {
  const [name, symbol, text, help] = {
    verified: ["green", "shield", tr("signée"), tr("Signature vérifiée : cette version n'a pas changé depuis que son auteur l'a écrite.")],
    unsigned: ["", null, tr("non signée"), tr("Écrite avant que Hush signe les versions.")],
    invalid: ["danger", "warning", tr("signature invalide"), tr("Cette version a été modifiée après avoir été signée, ou la signature n'est pas celle de son auteur.")],
  }[v.trust] ?? ["", null, "", ""];
  const e = el("span", "trust " + name, symbol && icon(symbol, 10), text);
  e.title = help;
  return e;
}

// ── The panel ──
async function readPast() {
  const at = head, inv = current;
  try {
    const list = await invoke("history", { inv });
    if (current !== inv) return;
    if (past.inv !== inv) unfolded = null;
    past = { at, inv, list };
    compared = new Map();
  } catch (e) {
    if (current !== inv) return;
    past = { at, inv, list: [], failed: wrong(e) };
  }
  if (panel === "history") drawPanel();
}
function historyPanel() {
  const fresh = past.inv === current && past.at === head, known_ = past.inv === current;
  if (!fresh) readPast();
  const list = el("div", "list versions", ...known_ ? past.failed ? [el("p", "wrong", past.failed)] : past.list.map(versionRow) : []);
  list.onscroll = () => { past.top = list.scrollTop; };
  const top = past.top;
  queueMicrotask(() => { if (top) list.scrollTop = top; });
  const top_ = el("header", "title", el("strong", "", tr("Historique")), el("small", "", tr("%lld versions", versions)));
  if (!byHandNow()) return [top_, el("hr"), list];
  const both = el("div", "pair", ...[["changes", tr("Changements")], ["versions", tr("Versions")]].map(([k, t]) => { const b = action(t, pastTab === k ? "on" : "", () => { pastTab = k; drawPanel(); }); b.setAttribute("aria-pressed", pastTab === k); return b; }));
  return [top_, both, el("hr"), pastTab === "changes" ? el("div", "list hands", ...changesList()) : list];
}
function versionRow(v, n) {
  const open = unfolded === v.id, what = el("span", "what", whatWasDone(v)), names_ = Object.keys(marks_).filter(k => marks_[k] === v.id).sort();
  what.dir = "auto";
  const line = el("button", "line_", el("span", "top", v.kind === "restore" ? icon("undo", 11) : "", what,
    ...names_.map(t => { const e = el("span", "flag", icon("tag", 10), el("bdi", "", t)); return e; }),
    v.stage ? el("span", v.stage === "draft" ? "soft" : "flag", v.stage === "draft" ? tr("brouillon") : tr("à envoyer")) : "",
    n ? "" : el("span", "now", tr("actuelle")), el("code", "", v.id.slice(0, 7))),
  el("span", "by", signer(v), el("span", "", "· " + day(v.date)), trust(v)));
  line.setAttribute("aria-expanded", open);
  line.onclick = () => { unfolded = open ? null : v.id; drawPanel(); $("panel").querySelector(`[data-id="${v.id}"] .line_`)?.focus({ preventScroll: true }); };
  const row = el("div", ["version", v.kind === "checkpoint" && "kept", open && "open"].filter(Boolean).join(" "), line, open ? unfolding(v, n) : "");
  row.dataset.id = v.id;
  return row;
}
function unfolding(v, n) {
  const box = el("div", "since"), acts = el("div", "row");
  if (n) {
    const show = d => { box.replaceChildren(el("h4", "", tr("Depuis cette version :")), ...differences(d)); if (panel === "history") placePanel(); };
    const d = compared.get(v.id);
    if (d) show(d); else invoke("diff", { inv: current, from: v.id }).then(d => { compared.set(v.id, d); show(d); }).catch(e => box.replaceChildren(el("p", "wrong", wrong(e))));
    if (writable) acts.append(action(tr("Revenir à cette version"), "", () => goBackTo(v)));
  }
  if (writable) acts.append(action(tr("Poser un jalon…"), "", () => nameVersion(v)));
  return el("div", "more", n ? box : "", acts.children.length ? acts : "");
}
/** One line per card or arrow added, taken away or changed. */
function differences(d) {
  const line = (sign, text, name) => { const t = el("span", "", text); t.dir = "auto"; return el("div", "diff " + name, el("b", "", sign), t); };
  const all = [
    ...d.added.map(i => line("+", i.title, "plus")), ...d.removed.map(i => line("−", i.title, "minus")),
    ...d.changed.flatMap(c => [line("~", c.after.title, "changed"), ...c.text.filter(l => l.tag !== " ").slice(0, 6).map(l => line(l.tag === "+" ? "+" : "−", l.text, (l.tag === "+" ? "plus" : "minus") + " words_"))]),
    ...d.links_added.map(l => line("+", tr("lien %@", l.label ?? "").trim(), "plus")), ...d.links_removed.map(l => line("−", tr("lien %@", l.label ?? "").trim(), "minus")),
  ];
  return all.length ? all : [el("p", "soft", tr("aucun changement"))];
}
async function goBackTo(v) {
  if (!await ask(tr("Revenir à cette version ?"), tr("Le projet redevient comme le %@. Rien n'est effacé : c'est une nouvelle version, et tu peux revenir en arrière.", day(v.date, "long")), tr("Revenir"))) return;
  unfolded = null;
  past.top = 0;
  change([{ op: "restore", version: v.id }]);
}
const nameVersion = v => form(tr("Poser un jalon"), tr("Un nom pour retrouver cet état, par exemple « rapport-client »."), [{ label: tr("Nom"), max: 60 }], tr("Poser"), async ([name]) => {
  // the same name would silently leave the other version
  if (marks_[name] && marks_[name] !== v.id) throw new Error(tr("Ce nom est déjà sur une autre version."));
  return change([{ op: "tag", name, version: v.id }]);
});

/** Under a card's window: who added it, and what it was called at each change. */
function cardPast(i) {
  const box = el("section", "past", el("h3", "", tr("Historique")), el("p", "soft", tr("%@ par %@", day(i.created, "long"), i.added_by ?? "?")));
  invoke("item_history", { inv: current, item: i.uuid }).then(list => { box.append(...list.map(({ version: v, title }) => {
    const name = el("span", "", title == null ? tr("supprimé") : `« ${title} »`);
    name.dir = "auto";
    return el("div", "was", el("code", "", v.id.slice(0, 7)), el("div", "words", name, el("small", "", signer(v), el("span", "", "· " + day(v.date)))));
  })); box.scrollIntoView({ block: "start" }); }).catch(e => box.append(el("p", "wrong", wrong(e))));
  return box;
}

// ── Two people changed the same thing ──
const LABELS = { title: tr("Titre"), text: tr("Notes"), url: tr("Adresse"), source: tr("Source"), entity_type: tr("Type"), color: tr("Couleur"), starred: tr("Étoile"), tags: tr("Étiquettes"), date: tr("Date"), place: tr("Lieu"), folder: tr("Dossier"), file: tr("Fichier") };
const SHADES = { blue: tr("Bleu"), violet: tr("Violet"), green: tr("Vert"), amber: tr("Ambre"), red: tr("Rouge"), grey: tr("Gris") };
function valueOf(f, i) {
  const of = {
    title: () => i.title, text: () => i.text, url: () => i.url, source: () => i.source, entity_type: () => i.entity_type && typeName(i), color: () => SHADES[i.color] ?? i.color, starred: () => i.starred ? tr("oui") : tr("non"),
    tags: () => i.tags?.join(", "), file: () => i.file?.name, folder: () => i.folder && [...items, ...trash].find(x => x.uuid === i.folder)?.title,
  }[f];
  return (of ? of() : i.fields?.find(x => x.name.toLowerCase() === f.toLowerCase())?.value) || tr("(vide)");
}
let choosing = null;
function drawClash() {
  const e = $("clash"), seen = writable && clashes.length > 0;
  e.hidden = !seen;
  $("project").classList.toggle("clashing", seen);
  if (seen) {
    const who = [...new Set(clashes.map(c => c.author))].sort().join(", ");
    e.replaceChildren(icon("warning", 14), el("span", "", tr("%lld éléments modifiés des deux côtés (toi et %@) : choisis quelle version garder.", clashes.length, who)), action(tr("Choisir"), "main", chooseSides));
  }
  choosing?.();
}
function chooseSides() {
  if (choosing) return;
  const body = el("div", "sides");
  choosing = () => {
    const top = body.scrollTop;
    body.replaceChildren(...clashes.length ? clashes.map(clashCard) : [nothing("check", tr("Tout est tranché"), tr("Il n'y a plus de conflit dans ce projet."))]);
    body.scrollTop = top;
  };
  choosing();
  const d = sheet("clashes", () => { choosing = null; board.focus(); }, el("header", "", el("h2", "", tr("Conflits")), closer(() => d.close())),
    el("p", "soft", tr("Vous avez modifié la même chose tous les deux. Ta version reste en place tant que tu n'as pas choisi ; l'autre est gardée dans l'historique quoi qu'il arrive.")), body);
}
function clashCard(c) {
  const name = el("strong", "", c.ours.title), side = (title, i, f, mine) => { const v = el("p", "", valueOf(f, i)); v.dir = "auto"; return el("div", mine ? "side mine" : "side", el("small", "", title), v); };
  name.dir = "auto";
  const both = [[tr("Garder la mienne"), "", false], [tr("Prendre celle de %@", c.author), "main", true]].map(([t, k, theirs]) => action(t, k, async () => {
    both.forEach(b => { b.disabled = true; });
    if (!await change([{ op: "resolve", item: c.item, theirs }])) both.forEach(b => { b.disabled = false; });
  }));
  const sign = icon(symbol(c.ours), 14), e = el("article", "", el("header", "", sign, name),
    ...c.fields.map(f => el("section", "", heading(LABELS[f] ?? fieldName(f, [{ name: f }])), el("div", "pair_", side(tr("Ta version"), c.ours, f, true), side(tr("Version de %@", c.author), c.theirs, f, false)))), el("div", "row end", ...both));
  sign.style.color = tint(c.ours);
  return e;
}
