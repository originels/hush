// The window of searches: connect a service, make one's own searches, start one, then choose what is added.
// Same steps as on the Mac (ExploreSheet.swift). Nothing leaves before « Faire un essai » or « Lancer la recherche »,
// and nothing is added before « Ajouter ». The keys never come back from the core: only whether there is one.

const EXPLORE_LOOKS = ["globe", "envelope", "person", "building.2", "network", "mappin.and.ellipse", "photo", "tag", "flag", "scope"];
const EXPLORE_DETAILS = ["E-mail", "Nom complet", "Pseudo", "Téléphone", "Adresse", "Ville", "Pays", "Adresse IP", "Date"];
const EXPLORE_PLACES = new Set(["Adresse", "Ville", "Pays", "Lieu", "Coordonnées"]);
const BRACES = /\{([\p{L}\p{N}_]+)\}/gu;

/** A question to the core: see hush_explore::Explorer::answer. */
const askCore = (op, more) => invoke("explore", { ask: { op, inv: current, ...more } });
const boxNames = s => [...new Set([...(s.path + " " + (s.post ? s.body : "")).matchAll(BRACES)].map(m => m[1]))];
const boxOf = (s, n) => ({ def: "", ...s.boxes[n], label: s.boxes[n]?.label || (n[0].toUpperCase() + n.slice(1)).replaceAll("_", " ") });
/** The detail a value makes under its own name. */
const ownDetail = k => { const t = k.replace(/[_.]/g, " "); return "field:" + t[0].toUpperCase() + t.slice(1); };
const originOf = u => /^https:\/\/[^/?#]+/i.exec(u.trim())?.[0].toLowerCase() ?? "";
/** The request as it will leave, without the key. */
function requestOf(s, base) {
  const put = (t, how) => t.replace(BRACES, (m, n) => { const v = boxOf(s, n).def; return v ? how(v) : m; });
  return `${s.post ? "POST" : "GET"} ${base}${put(s.path, v => encodeURIComponent(v).replaceAll("%40", "@"))}${s.post ? "\n" + put(s.body, v => v) : ""}`;
}

/** `from`: the card it starts from. */
async function explore(from = null) {
  let book = { services: [], plain: false }, picked = "", values = {}, turn = 0, busy_ = false;
  const d = sheet("card-sheet explore", () => { turn++; for (const u of urls) URL.revokeObjectURL(u); if (page === "graph") board.focus(); });
  const urls = [];
  const searches = () => {
    const l = book.services.flatMap(s => s.searches.filter(q => !q.hidden).map(q => ({ s, q }))), t = byId(from)?.entity_type;
    // from a card, the searches made for its type come first
    return t ? [...l.filter(x => x.q.on.includes(t)), ...l.filter(x => !x.q.on.includes(t))] : l;
  };
  const home = () => book.services.length ? searches().length ? searchPage() : managePage() : nonePage();

  // ── pieces ──
  const warning = el("p", "amber");
  warning.setAttribute("role", "alert");
  const warn = t => { warning.textContent = t; warning.hidden = !t; if (t) warning.scrollIntoView({ block: "nearest" }); };
  /** `main`: the text of the button that goes on, and what it does. */
  function draw(title, detail, inside, foot, main, act, keep) {
    const top = keep ? d.querySelector(".middle")?.scrollTop ?? 0 : 0, go = main && el("button", "button main", main), f = el("form", "", el("header", "", el("div", "", el("h2", "", title), detail ? el("p", "soft", detail) : ""), closer(() => d.close())), el("div", "middle", ...inside, warning), el("footer", "", ...foot, el("span", "gap"), go || ""));
    warn("");
    f.onsubmit = e => { e.preventDefault(); if (go && !go.disabled && !busy_) act(); };
    d.replaceChildren(f);
    f.querySelector(".middle").scrollTop = top;
    if (!keep) (f.querySelector(".middle input:not([type=checkbox]), .middle textarea") ?? go ?? f.querySelector("button")).focus({ preventScroll: true, focusVisible: false });
    return go;
  }
  const box = (label, value, act, more = {}) => {
    const e = el(more.area ? "textarea" : "input", more.code ? "code" : "");
    Object.assign(e, { value, autocomplete: "off", spellcheck: false, dir: more.code ? "ltr" : "auto", placeholder: more.hint ?? "", ...more.secret ? { type: "password" } : {} });
    e.setAttribute("aria-label", label);
    e.oninput = () => act(e.value);
    return e;
  };
  const part = (title, ...x) => el("section", "", el("h3", "", title), ...x), hint = t => el("p", "hint_", t), note = (...x) => el("div", "note_", ...x);
  const choices = (all, now, act) => {
    const p = el("div", "answers", ...all.map(([v, t]) => { const b = action(t, v === now ? "on" : "", () => act(v)); b.setAttribute("aria-pressed", v === now); return b; }));
    return p;
  };
  const pickOne = (label, all, now, act) => {
    const s = el("select", "", ...all.map(([v, t]) => { const o = el("option", "", t); o.value = v; o.selected = v === now; return o; }));
    s.setAttribute("aria-label", label);
    s.onchange = () => act(s.value);
    return s;
  };
  const dots = t => el("div", "waiting_", el("div", "spin"), el("p", "soft", t));
  async function keep(services) {
    if (busy_) return false;
    busy_ = true;
    try { book = await askCore("keep", { services }); return true; } catch (e) { warn(wrong(e)); return false; } finally { busy_ = false; }
  }
  /** Waits on the network; « Annuler » forgets what comes back. */
  async function wait(title, s, work, back, then) {
    const mine = ++turn;
    draw(title, "", [dots(s.tor ? tr("Demande envoyée par Tor à %@", s.host) : tr("Demande envoyée à %@", s.host))], [action(tr("Annuler"), "", () => { turn++; back(); })]);
    try {
      const r = await work();
      if (mine === turn) await then(r, mine);
    } catch (e) { if (mine === turn) trouble(e, s, back); }
  }
  function trouble(e, s, back) {
    const title = { bad_key: tr("Clé refusée"), no_key: tr("Clé refusée"), limit: tr("Limite atteinte"), tor_refused: tr("Demande refusée"), no_tor: tr("Tor ne répond pas") }[e?.code] ?? tr("La recherche n'a pas marché");
    const own = book.services.find(x => x.id === s?.id);
    draw(title, s?.name ?? "", [note(el("strong", "", tr("Rien n'a été ajouté.")), hint(wrong(e)))], [own ? action(tr("Modifier le service"), "", () => servicePage(structuredClone(own))) : ""], tr("Retour"), back);
  }

  // ── no service yet ──
  function nonePage() {
    draw(tr("Exploration"), "", [nothing("powerplug", tr("Aucune API connectée"), tr("Hush ne cherche rien tout seul. Connecte un service que tu utilises, puis crée tes propres recherches."))], [], tr("Connecter une API"), () => servicePage());
  }

  // ── a service ──
  function servicePage(s = { id: "", name: "", base: "https://", place: "head", field: "X-Api-Key", tor: true, heads: [], searches: [] }, again) {
    const fresh = !s.id, old = book.services.find(x => x.id === s.id), redraw = () => servicePage(s, true);
    // the key kept goes with the address it was written for
    const has = () => !!old?.has_key && originOf(old.base) === originOf(s.base);
    const key = box(tr("Clé"), s.key ?? "", v => { s.key = v; }, { code: true, secret: true, hint: has() ? tr("Déjà enregistrée") : "" });
    const heads = el("div", "column_", ...s.heads.map((h, i) => el("div", "across_", box(tr("Nom"), h[0], v => { h[0] = v; }, { code: true, hint: tr("Nom") }), box(tr("Valeur"), h[1], v => { h[1] = v; }, { code: true, hint: tr("Valeur") }), tool("close", tr("Retirer"), () => { s.heads.splice(i, 1); redraw(); }, 12))));
    const more = action(tr("Ajouter un en-tête"), "small_", () => { s.heads.push(["", ""]); redraw(); });
    draw(fresh ? tr("Connecter une API") : tr("Modifier le service"), fresh ? tr("D'abord le service et ta clé. Ensuite, tes recherches.") : "", [
      part(tr("Nom"), box(tr("Nom"), s.name, v => { s.name = v; })),
      part(tr("Adresse du service"), box(tr("Adresse du service"), s.base, v => { s.base = v; key.placeholder = has() ? tr("Déjà enregistrée") : ""; }, { code: true }), hint(tr("Ta clé n'est envoyée qu'à cette adresse. Chaque recherche ajoute sa propre suite."))),
      part(tr("Ta clé"), choices([["head", tr("Dans un en-tête")], ["url", tr("Dans le lien")], ["none", tr("Pas de clé")]], s.place, v => { if (["X-Api-Key", "api_key", ""].includes(s.field)) s.field = v === "url" ? "api_key" : "X-Api-Key"; s.place = v; redraw(); }),
        s.place === "none" ? "" : el("div", "two_", el("label", "field_", tr("Nom de la clé"), box(tr("Nom de la clé"), s.field, v => { s.field = v; }, { code: true })), el("label", "field_", tr("Clé"), key)),
        s.place === "none" ? "" : hint(book.plain ? tr("Ce coffre n'a pas de mot de passe : il ne peut pas garder une clé. Ajoute un mot de passe dans les réglages.") : tr("Elle reste chiffrée sur ton ordinateur, jamais dans le projet."))),
      part(tr("Connexion"), choices([[true, tr("Par Tor")], [false, tr("Directe")]], s.tor, v => { s.tor = v; redraw(); }), hint([s.tor ? tr("Le service ne voit pas ton adresse IP.") : tr("Le service voit ton adresse IP."), s.place !== "none" && tr("Il te reconnaît par ta clé.")].filter(Boolean).join(" "))),
      part(tr("En-têtes en plus"), heads, more),
    ], [fresh ? book.services.length ? action(tr("Annuler"), "", managePage) : "" : action(tr("Déconnecter"), "danger", async () => { if (await keep(book.services.filter(x => x.id !== s.id))) home(); })],
    fresh ? tr("Créer une recherche") : tr("Enregistrer"), async () => {
      s.name = s.name.trim();
      s.base = s.base.trim();
      if (!s.key) delete s.key;
      s.heads = s.heads.filter(h => h.some(Boolean));
      if (!s.name) return warn(tr("Donne un nom à ce service."));
      if (!/^https:\/\/[^/{}\s?#]+\.[^{}\s?#]+$/.test(s.base)) return warn(tr("L'adresse doit commencer par https://"));
      if (s.place !== "none" && !s.field.trim()) return warn(tr("Écris le nom que le service donne à la clé."));
      if (s.place !== "none" && !s.key && !has()) return warn(tr("Écris la clé de ce service."));
      if (!await keep(fresh ? [...book.services, s] : book.services.map(x => x.id === s.id ? s : x))) return;
      delete s.key;
      if (fresh) searchForm(book.services.at(-1)); else managePage();
    }, again);
  }

  // ── a search ──
  function searchForm(s, q = { id: "", name: "", icon: "globe", post: false, path: "/", body: "", boxes: {}, on: [], list: null, roles: {}, kind: "", link: tr("trouvé"), dup: "merge", hidden: false }) {
    let tab = "ask", tried = null;
    const tries = {};
    const askFault = () => !q.name.trim() ? tr("Donne un nom à cette recherche.") : !q.path.startsWith("/") ? tr("La suite du lien commence par /") : !boxNames(q).length ? tr("Écris au moins une case entre accolades, par exemple {domaine}.") : "";
    const titled = () => Object.values(q.roles).includes("title");
    function go(t) {
      let say = "";
      const first = tr("Fais d'abord un essai : Hush lit la réponse pour toi.");
      if (t !== "ask" && (say = askFault())) t = "ask";
      else if (t !== "ask" && !Object.keys(q.roles).length) { t = "ask"; say = first; } else if (t === "cards" && !titled()) { t = "answer"; say = tr("Choisis ce qui sert de titre à la carte."); }
      tab = t;
      page_();
      warn(say);
    }
    const page_ = again => draw(q.id ? tr("Modifier la recherche") : tr("Nouvelle recherche"), s.name, [el("section", "", choices([["ask", tr("1. Demande")], ["answer", tr("2. Réponse")], ["cards", tr("3. Cartes")]], tab, go)), ...{ ask: askTab, answer: answerTab, cards: cardsTab }[tab]()],
      [action(tr("Annuler"), "", managePage)], ...{ ask: [tr("Faire un essai"), tryIt], answer: [tr("Suite"), () => go("cards")], cards: [tr("Enregistrer la recherche"), save] }[tab], again);
    function askTab() {
      const cases = el("div", "column_"), seen = el("p", "code"), trials = el("section");
      seen.dir = "ltr";
      const see = () => { seen.textContent = requestOf(q, s.base); };
      const drawBoxes = () => {
        const l = boxNames(q), set = (n, k, v) => { q.boxes[n] = { ...boxOf(q, n), [k]: v }; see(); };
        cases.replaceChildren(...l.length ? l.map(n => { const c = el("code", "", `{${n}}`); c.dir = "ltr"; return el("div", "across_", c, box(tr("Son nom à l'écran"), boxOf(q, n).label, v => set(n, "label", v), { hint: tr("Son nom à l'écran") }), box(tr("Remplie d'avance"), boxOf(q, n).def, v => set(n, "def", v), { hint: tr("Remplie d'avance") })); }) : [hint(tr("Aucune case pour l'instant."))]);
        trials.hidden = !l.length;
        trials.replaceChildren(el("h3", "", tr("Valeurs pour l'essai")), el("div", "column_", ...l.map(n => box(boxOf(q, n).label, tries[n] ?? boxOf(q, n).def, v => { tries[n] = v; }, { hint: boxOf(q, n).label }))), hint(tr("L'essai envoie une vraie demande à %@. Il compte dans ta limite.", s.host)));
        see();
      };
      const start = el("span", "soft", s.base), path = box(tr("Lien"), q.path, v => { q.path = v; drawBoxes(); }, { code: true }), whole = el("div", "address_", start, path);
      whole.dir = "ltr";
      drawBoxes();
      return [part(tr("Nom de la recherche"), box(tr("Nom de la recherche"), q.name, v => { q.name = v; })),
        part(tr("Icône"), el("div", "icons_", ...EXPLORE_LOOKS.map((l, n) => { const b = tool(l, tr("Icône %lld", n + 1), () => { q.icon = l; page_(true); }, 16); b.classList.toggle("on", l === q.icon); b.setAttribute("aria-pressed", l === q.icon); return b; }))),
        part(tr("Façon de demander"), choices([[false, tr("GET, tout est dans le lien")], [true, tr("POST, avec un contenu")]], q.post, v => { q.post = v; if (v && !q.body) q.body = `{"${tr("valeur")}": "{${tr("valeur")}}"}`; page_(true); })),
        part(tr("Lien"), whole, hint(tr("Mets entre accolades ce que tu veux remplir à chaque fois : {domaine}, {nom}, {ville}… Hush crée une case pour chacun."))),
        q.post ? part(tr("Contenu envoyé"), box(tr("Contenu envoyé"), q.body, v => { q.body = v; drawBoxes(); }, { code: true, area: true })) : "",
        part(tr("Tes cases"), cases), el("section", "", note(el("h3", "", tr("Aperçu de la demande")), seen)), trials];
    }
    function tryIt() {
      const say = askFault(), v = Object.fromEntries(boxNames(q).map(n => [n, (tries[n] ?? boxOf(q, n).def).trim()]));
      if (say) return warn(say);
      if (Object.values(v).some(x => !x)) return warn(tr("Remplis les valeurs pour l'essai."));
      wait(tr("Essai en cours"), s, () => askCore("try", { service: s, search: q, values: v }), () => page_(), r => {
        if (!r.count) { page_(); return warn(tr("Le service a répondu, mais sans aucun résultat. Essaie avec une autre valeur.")); }
        tried = r;
        const old = q.roles;
        q.list = r.list;
        // what was already chosen stays
        q.roles = { ...r.roles, ...Object.fromEntries(Object.entries(old).filter(([k]) => k in r.first)) };
        if (Object.values(old).includes("title")) for (const k in q.roles) if (q.roles[k] === "title" && old[k] !== "title") q.roles[k] = ownDetail(k);
        tab = "answer";
        page_();
      });
    }
    const roles = () => [["", tr("Ne pas garder")], ["title", tr("Titre de la carte")], ...EXPLORE_DETAILS.map(k => ["field:" + k, shownName(k)]), ["other", tr("Autre détail")], ["photo", tr("Photo de profil")], ["image", tr("Image")], ["link", tr("Lien")], ["lat", tr("Latitude")], ["lon", tr("Longitude")]];
    function answerTab() {
      const rank = k => q.roles[k] === "title" ? 0 : q.roles[k] ? 1 : 2;
      return [hint(tried ? tr("Voici un résultat de l'essai. Dis à Hush quoi garder, et comme quoi.") : tr("Ce que tu gardes de chaque résultat. Refais un essai pour voir les valeurs.")),
        tried?.lists.length > 1 ? part(tr("Où sont les résultats"), pickOne(tr("Où sont les résultats"), tried.lists.map(l => [l.path, `${l.path || tr("Toute la réponse")} (${l.count})`]), q.list, v => { q.list = v; q.roles = {}; tryIt(); }), hint(tr("Changer d'endroit refait un essai."))) : "",
        el("section", "roles", ...Object.keys(q.roles).sort((a, b) => rank(a) - rank(b) || a.localeCompare(b)).map(k => {
          const r = q.roles[k], other = r.startsWith("field:") && !EXPLORE_DETAILS.includes(r.slice(6)), value = el("span", "", tried?.first[k] ?? "");
          value.dir = "auto";
          return el("div", "role_", el("div", "words", el("code", "", k), value), el("div", "column_", pickOne(tr("Garder %@ comme", k), roles(), other ? "other" : r, v => {
            // one title only
            if (v === "title") for (const o in q.roles) if (q.roles[o] === "title") q.roles[o] = ownDetail(o);
            q.roles[k] = v === "other" ? ownDetail(k) : v;
            page_(true);
          }), other ? box(tr("Nom du détail"), r.slice(6), v => { q.roles[k] = "field:" + v; }, { hint: tr("Nom du détail") }) : ""));
        })), hint(tr("Un lieu va aussi dans la Cartographie, une date dans la Chronologie, une image dans la Médiathèque."))];
    }
    function cardsTab() {
      const kinds = [...MAIN, ...q.on.filter(t => !MAIN.includes(t))];
      const typeButton = (t, act) => { const b = action(t, "", () => typeMenu(d, b, q.kind || "autre", act)); b.append(icon("down", 11)); return b; };
      return [el("section", "two_", el("div", "field_", tr("Type des cartes créées"), pickOne(tr("Type des cartes créées"), [["", tr("Selon le titre")], ...DATA.groups.flatMap(([, l]) => l).filter((t, n, l) => l.indexOf(t) === n).map(t => [t, typeLabel(t)]), ["autre", typeLabel("autre")]], q.kind, v => { q.kind = v; })),
        el("label", "field_", tr("Mot écrit sur le lien"), box(tr("Mot écrit sur le lien"), q.link, v => { q.link = v; }))),
      part(tr("Si la carte existe déjà, proposer d'abord de"), choices([["merge", tr("la compléter")], ["new", tr("créer une autre carte")], ["skip", tr("ne rien faire")]], q.dup, v => { q.dup = v; page_(true); })),
      part(tr("Proposer cette recherche sur les cartes de type"), el("div", "chips", ...kinds.map(t => { const on = q.on.includes(t), b = action(typeLabel(t), on ? "chip on" : "chip", () => { q.on = on ? q.on.filter(x => x !== t) : [...q.on, t]; page_(true); }); b.setAttribute("aria-pressed", on); return b; }), (() => { const b = typeButton(tr("Plus de types"), t => { if (!q.on.includes(t)) q.on.push(t); page_(true); }); b.classList.add("chip"); return b; })())),
      hint(tr("Dans tous les cas, Hush te demande avant d'ajouter quoi que ce soit."))];
    }
    async function save() {
      if (askFault()) return go("cards");
      q.roles = Object.fromEntries(Object.entries(q.roles).filter(([, r]) => r && r !== "field:"));
      q.boxes = Object.fromEntries(Object.entries(q.boxes).filter(([n]) => boxNames(q).includes(n)));
      if (!titled()) return go("cards");
      const i = book.services.findIndex(x => x.id === s.id), l = book.services[i].searches, j = q.id ? l.findIndex(x => x.id === q.id) : l.length;
      if (!await keep(book.services.map((x, n) => n === i ? { ...x, searches: [...l.slice(0, j), q, ...l.slice(j + 1)] } : x))) return;
      picked = book.services[i].searches[j].id;
      values = {};
      home();
    }
    page_();
  }

  // ── my searches ──
  function managePage(again) {
    const edit = async f => { const l = structuredClone(book.services); f(l); if (await keep(l)) managePage(true); };
    draw(tr("Mes recherches"), tr("L'ordre ici est celui de la page Exploration."), book.services.map((s, i) => el("section", "note_ service_",
      el("div", "across_", el("div", "words", el("strong", "", s.name), el("small", "", `${s.host} · ${s.tor ? tr("par Tor") : tr("connexion directe")}`)), action(tr("Modifier"), "", () => servicePage(structuredClone(s)))),
      ...s.searches.map((q, j) => {
        const up = tool("up", tr("Monter"), () => edit(l => { const a = l[i].searches; [a[j - 1], a[j]] = [a[j], a[j - 1]]; }), 13);
        up.disabled = !j;
        return el("div", q.hidden ? "across_ off" : "across_", icon(q.icon, 15), el("span", "words", q.name), up, tool(q.hidden ? "eyeoff" : "eye", q.hidden ? tr("Montrer") : tr("Cacher"), () => edit(l => { l[i].searches[j].hidden = !q.hidden; })),
          tool("copy", tr("Copier"), () => edit(l => l[i].searches.splice(j + 1, 0, { ...structuredClone(q), id: "", name: tr("%@ (copie)", q.name) }))), tool("pencil", tr("Modifier"), () => searchForm(s, structuredClone(q))), tool("trash", tr("Supprimer"), () => edit(l => l[i].searches.splice(j, 1))));
      }), action(tr("Nouvelle recherche"), "small_", () => searchForm(s)))),
    [action(tr("Connecter une autre API"), "", () => servicePage())], tr("Terminé"), () => searches().length ? home() : d.close(), again === true);
  }

  // ── search ──
  function searchPage() {
    const all = searches(), now = all.find(x => x.q.id === picked) ?? all[0], { s, q } = now, names = boxNames(q), card_ = byId(from), leaving = el("dl", "leaving");
    // what was typed, what the search says, or what the card has
    const value = n => values[n] ?? (boxOf(q, n).def || (!card_ ? "" : n === names[0] ? card_.title : card_.fields?.find(f => f.name.toLowerCase() === n.toLowerCase())?.value ?? ""));
    const ready = () => names.every(n => value(n).trim());
    const tell = () => {
      const row = (a, b) => { const v = el("dd", "", b); v.dir = "auto"; return [el("dt", "", a), v]; };
      leaving.replaceChildren(...row(tr("Vers"), s.host), ...names.flatMap(n => row(boxOf(q, n).label, value(n).trim() || tr("(vide)"))), ...row(tr("Ta clé"), s.place === "none" ? tr("aucune") : tr("oui, cachée ici")), ...row(tr("Ton adresse IP"), s.tor ? tr("non, la demande passe par Tor") : tr("oui, connexion directe")));
      if (go) go.disabled = !ready();
    };
    let go = null;
    go = draw(tr("Exploration"), card_ ? tr("Depuis la carte « %@ »", card_.title) : "", [
      el("div", "tiles_", ...all.map(x => { const b = el("button", x === now ? "tile_ on" : "tile_", icon(x.q.icon, 17), el("span", "words", el("strong", "", x.q.name), el("small", "", x.s.name))); b.type = "button"; b.setAttribute("aria-pressed", x === now); b.onclick = () => { picked = x.q.id; values = {}; searchPage(); }; return b; })),
      el("section", names.length > 1 ? "two_" : "", ...names.map(n => el("label", "field_", boxOf(q, n).label, box(boxOf(q, n).label, value(n), v => { values[n] = v; tell(); })))),
      el("section", "", note(el("h3", "", tr("Ce qui part")), leaving)),
    ], [action(tr("Mes recherches"), "", managePage)], tr("Lancer la recherche"), () => {
      const v = Object.fromEntries(names.map(n => [n, value(n).trim()])), asked = Object.values(v).join(", ");
      picked = q.id;
      values = v;
      // typed by hand: the card that has this very name is the one it starts from
      from ??= items.find(i => !i.file && i.kind !== "folder" && Object.values(v).some(x => x.toLowerCase() === i.title.toLowerCase()))?.uuid ?? null;
      wait(tr("Recherche en cours"), s, () => askCore("run", { service: s.id, search: q.id, values: v, from }), searchPage, async (r, mine) => {
        if (!r.found.length) return draw(tr("Aucun résultat"), s.name, [el("div", "waiting_", el("strong", "", tr("Rien pour « %@ »", asked)), el("p", "soft", tr("Le service a répondu, mais il ne connaît pas cette valeur.")))], [], tr("Nouvelle recherche"), searchPage);
        const list = [];
        for (const f of r.found) list.push({ f, on: !f.same || q.dup !== "skip", merge: !!f.same && q.dup !== "new", dated: f.fields.length > 0 && (await invoke("read_dates", { dates: f.fields.map(x => ({ name: x.name, value: x.value })), how: asWritten }).catch(() => [])).some(Boolean) });
        if (mine === turn) results(list, s, q, asked);
      });
    });
    tell();
  }

  // ── what came back ──
  function results(list, s, q, asked) {
    const pictures = f => [...f.photo ? [f.photo] : [], ...f.images], every = list.flatMap(c => pictures(c.f)), hosts = [...new Set(every.map(u => URL.canParse(u) ? new URL(u).host : ""))].filter(Boolean).slice(0, 3).join(", ");
    let seen = null;
    const place_ = (symbol, t) => el("span", "", icon(symbol, 12), t);
    const row = c => {
      const { f } = c, tick = el("input"), title = el("strong", "", f.title), told = f.fields.slice(0, 6).map(x => x.value).join(" · ");
      Object.assign(tick, { type: "checkbox", checked: c.on });
      tick.onchange = () => { c.on = tick.checked; page_(true); };
      title.dir = "auto";
      const shot = u => { const e = el("span", u === f.photo ? "shot round_" : "shot"); if (seen?.has(u)) { const i = new Image(); i.alt = ""; i.src = seen.get(u); e.append(i); } else e.append(icon("photo", 16)); return e; };
      return el("div", c.on ? "result" : "result off", el("label", "tick", tick, el("span", "", el("span", "named", icon(symbol({ kind: "entity", entity_type: f.kind }), 13), title), told ? el("small", "", told) : "")),
        el("div", "goes", place_("network", tr("Topologie")), f.fields.some(x => EXPLORE_PLACES.has(base(x.name))) ? place_("globe", tr("Cartographie")) : "", c.dated ? place_("calendar", tr("Chronologie")) : "", pictures(f).length ? place_("folder", tr("Médiathèque")) : ""),
        pictures(f).length ? el("div", "shots", ...pictures(f).slice(0, 4).map(shot), el("small", "", !f.photo ? tr("Image") : c.merge && f.same?.photo ? tr("Image, la carte garde sa photo actuelle") : tr("Photo de profil de la carte"))) : "",
        f.same ? el("div", "twin_", el("p", "amber", tr("Déjà dans ce projet : carte « %@ »", f.same.title)), c.on ? choices([[true, tr("Compléter la carte")], [false, tr("Créer une autre carte")]], c.merge, v => { c.merge = v; page_(true); }) : "") : "");
    };
    async function showThem() {
      const mine = turn;
      seen = new Map();
      page_(true);
      for (const u of new Set(every)) {
        // one that does not come keeps its empty place
        const r = await askCore("image", { service: s.id, url: u }).catch(() => null);
        if (mine !== turn) return;
        if (!r) continue;
        const url = URL.createObjectURL(new Blob([Uint8Array.from(atob(r.data), c => c.charCodeAt(0))]));
        urls.push(url);
        seen.set(u, url);
        if (d.contains(d.querySelector(".results"))) page_(true);
      }
    }
    function page_(again) {
      const n = list.filter(c => c.on).length, at = again ? [...d.querySelectorAll("button, input")].indexOf(document.activeElement) : -1;
      const go = draw(tr("%lld résultats", list.length), tr("%@, pour « %@ ». Rien n'est encore dans ton projet.", q.name, asked), [
        every.length && !seen ? el("section", "note_ across_", el("p", "words", tr("%lld images sont sur %@. Hush ne les a pas encore demandées.", every.length, hosts)), action(tr("Voir les images"), "", showThem)) : "",
        el("section", "results", ...list.map(row)),
        byId(from) ? el("section", "", note(hint(tr("Les nouvelles cartes seront reliées à « %@ ».", byId(from).title)))) : "",
        !seen && list.some(c => c.on && pictures(c.f).length) ? el("section", "", note(hint(`${tr("En ajoutant, Hush télécharge aussi les images cochées depuis %@.", hosts)} ${s.tor ? tr("Il passe par Tor, et ta clé ne part pas vers ce site.") : tr("La connexion est directe, et ta clé ne part pas vers ce site.")}`))) : "",
      ], [action(tr("Ne rien ajouter"), "", () => d.close())], n ? tr("Ajouter %lld résultats", n) : tr("Ajouter"), add, again);
      go.disabled = !n;
      if (at >= 0) d.querySelectorAll("button, input")[at]?.focus({ preventScroll: true, focusVisible: false });
    }
    async function add() {
      const picks = list.filter(c => c.on).map(c => ({ found: c.f, into: c.merge ? c.f.same?.item ?? null : null }));
      if (!await signed().catch(e => { warn(wrong(e)); return false; })) return;
      turn++;
      draw(tr("Ajout en cours"), "", [dots("")], []);
      const inv = current;
      try {
        const out = await addFound({ service: s.id, picks, from: byId(from) ? from : null, link: q.link, source: `${s.name}, ${new Date().toLocaleDateString(lang)}` });
        d.close();
        if (current !== inv) return;
        toast([out.added.length && tr("%lld cartes ajoutées", out.added.length), out.completed.length && tr("%lld cartes complétées", out.completed.length), out.missing && tr("%lld images n'ont pas pu être téléchargées", out.missing)].filter(Boolean).join(", "), tr("Annuler"), () => step("undo"));
        const u = out.added[0] ?? out.completed[0];
        if (u) bring(u);
      } catch (e) { if (d.isConnected) trouble(e, s, () => page_()); else toast(wrong(e)); }
    }
    page_();
  }

  draw(tr("Exploration"), "", [dots("")], []);
  try { book = await askCore("book"); } catch (e) { return trouble(e, null, () => d.close()); }
  if (d.isConnected) home();
}

/** Adds the results chosen after the changes before them, as one version that can be undone. */
function addFound(what) {
  const inv = current;
  waiting++;
  status("saving");
  const run = pending.then(async () => {
    let out = null, state = null, failed = null;
    try { out = await askCore("add", what); } catch (e) { failed = e; }
    // what was added before a fault shows too
    try { state = await invoke("project", { inv }); } catch {}
    if (current === inv) {
      waiting--;
      if (state) {
        if (out?.before && state.head !== out.before) { if (out.before !== head) forgetSteps(); undos = [...undos.slice(-99), out.before]; redos = []; } else if (state.head !== head) forgetSteps();
        taken(state);
        if (!waiting) { settle(state); status("saved"); }
      } else status("failed");
    }
    if (failed) throw failed;
    return out;
  });
  pending = run.catch(() => null);
  return run;
}

// ── The picture of a card ──
/** The image shown in the place of a card's icon, if it is still there. */
const photoOf = i => i.photo ? items.find(x => x.uuid === i.photo && x.kind === "image") : null;
/** The round picture of a card with its icon in a corner; without a picture, its icon as it was. */
function faceOf(i, size, wide) {
  const p = photoOf(i);
  if (!p) return round(i, size);
  const face = el("span", "shown_", icon("photo", 14)), e = el("span", "portrait_", face, el("span", "kind_", icon(symbol(i), wide > 60 ? 15 : 9)));
  e.style.setProperty("--wide", wide + "px");
  face.classList.toggle("veiled", isCovered(p.uuid));
  picture(p, face);
  return e;
}
/** Its picture in large: a click changes it. */
function photoButton(i, after) {
  const b = el("button", "photo_", photoOf(i) ? faceOf(i, 0, 92) : round(i, 26));
  b.type = "button";
  b.title = tr("Changer la photo de profil");
  b.setAttribute("aria-label", b.title);
  b.style.setProperty("--tint", tint(i));
  b.disabled = !writable;
  b.onclick = () => choosePhoto(i, after);
  return b;
}
function choosePhoto(i, after) {
  const images = items.filter(x => x.kind === "image");
  const set = async what => { d.close(); await change([{ op: "photo", item: i.uuid, ...what }]); after?.(); };
  const f = el("form", "", el("header", "", el("div", "", el("h2", "", tr("Photo de profil")), el("p", "soft", i.title)), closer(() => d.close())),
    el("div", "middle", images.length ? el("section", "", el("h3", "", tr("Dans la Médiathèque")), el("div", "photos_", ...images.map(p => {
      const face = el("span", "shown_", icon("photo", 22)), b = el("button", p.uuid === i.photo ? "on" : "", face, el("small", "", p.title));
      b.type = "button";
      face.classList.toggle("veiled", isCovered(p.uuid));
      picture(p, face);
      b.onclick = () => set({ photo: p.uuid });
      return b;
    }))) : nothing("photo", tr("Aucune image dans la Médiathèque"), tr("Choisis une image sur ton ordinateur. Elle sera aussi rangée dans la Médiathèque."))),
    el("footer", "", i.photo ? action(tr("Retirer la photo"), "", () => set({ photo: null })) : "", el("span", "gap"), action(tr("Choisir une image…"), "main", async () => { const [path] = await invoke("pick_files", { images: true }); if (path) set({ path }); })));
  f.onsubmit = e => e.preventDefault();
  const d = sheet("card-sheet", () => {}, f);
}
