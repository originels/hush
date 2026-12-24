// Reading what a project holds: files and folders, web pages, the trash, and finding a card.
// As on the Mac (FilePreview.swift, WebLink.swift, OtherPages.swift, GraphFindBar).

// ── Web addresses ──
const HOSTS = new Set(DATA.hosts);
const ENDS = new Set("com net org info biz edu gov mil int xyz online site website web shop store blog dev tech cloud live stream club top fun space pro link page wiki news media games social chat forum community world life agency studio design art email network digital group team bio icu vip work today center company cat paris bzh alsace corsica moe lol red one".split(" "));
// endings of countries that are endings of files too
const NOT_SITES = "md sh py rs pl ps so cc ai".split(" ");
const regions = new Intl.DisplayNames("en", { type: "region", fallback: "none" });
function real(host) {
  const end = host.split(".").pop();
  return ENDS.has(end) || end.length === 2 && !NOT_SITES.includes(end) && (["uk", "eu", "su"].includes(end) || end !== "zz" && !!regions.of(end.toUpperCase()));
}
function service(host) {
  for (let p = host.split("."); p.length > 1; p = p.slice(1)) if (HOSTS.has(p.join("."))) return true;
  return false;
}
/** The page a text leads to, or null. Only http and https are ever opened. A bare address counts when `expected` (the
 *  detail holds addresses); when `free` (it may hold anything), it needs a real ending; else a known service or a path. */
function web(text, expected, free) {
  const t = (text ?? "").trim(), low = t.toLowerCase(), full = /^https?:\/\//.test(low);
  if (!t || t.length > 2048 || /\s/.test(t)) return null;
  if (!full && !/^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,24}(:[0-9]{1,5})?([/?#].*)?$/.test(low)) return null;
  let u;
  try { u = new URL(full ? t : "https://" + t); } catch { return null; }
  const host = u.hostname.replace(/\.$/, "");
  // the usual browser cannot open an onion address, and would tell the DNS about it
  if (!host.includes(".") || host.endsWith(".onion")) return null;
  if (!(full || expected || service(host) || t.includes("/") || low.startsWith("www.") || free && real(host))) return null;
  return u.href.replace(/[`{|}^\\]/g, encodeURIComponent);
}
function webOf(f) {
  const holdsName = n => { const s = fieldIcon(n, ""); return s.startsWith("logo:") || ["at", "person", "person.2", "envelope", "lock"].includes(s); };
  return web(f.value, ["Lien", "Site web", "Lien du profil"].includes(base(f.name)), !known(f.name) && f.value.includes(".") && !holdsName(f.name));
}
const visit = url => invoke("open_link", { url }).catch(outside);
/** A value, which opens its page when it is one. */
function linked(value, url) {
  if (!url) return value;
  const b = el("button", "page", value);
  // the whole address, whatever the text says
  b.title = `${tr("Ouvrir dans le navigateur")}\n${url}`;
  b.onclick = () => visit(url);
  return b;
}
function outside(e) {
  toast(e?.code === "may_run" ? tr("Ce fichier pourrait lancer un programme : Hush ne l'ouvre pas. Exporte-le si tu lui fais confiance.") : e?.code === "no_app" ? tr("Aucune app de cet ordinateur ne peut l'ouvrir.") : wrong(e));
}

// ── Files ──
const openFile = i => invoke("open_file", { inv: current, item: i.uuid }).catch(outside);
const exportFile = i => invoke("export", { inv: current, item: i.uuid }).then(done => done && toast(tr("Fichier exporté")), e => toast(wrong(e)));
const OPENS = tr("Ouvre une copie avec son app. La copie est effacée à la fermeture de Hush.");
const ending = f => f.name.includes(".") ? f.name.split(".").pop().toLowerCase() : "";
const TEXTS = "json xml csv tsv md markdown txt log yml yaml toml ini html htm css js ts py rs swift sh sql eml vcf".split(" ");
const isMarkdown = f => ["md", "markdown", "mdown", "mkd"].includes(ending(f)) || f.mime === "text/markdown";
function shownAs(f) {
  if (f.mime.startsWith("image/")) return "image";
  if (f.mime === "application/pdf" || ending(f) === "pdf") return "pdf";
  if (f.mime.startsWith("video/") || "mp4 m4v mov webm mkv 3gp".split(" ").includes(ending(f))) return "video";
  return f.mime.startsWith("text/") || TEXTS.includes(ending(f)) ? "text" : null;
}
const inside_ = u => items.filter(i => i.folder === u).sort((a, b) => (b.kind === "folder") - (a.kind === "folder") || a.title.localeCompare(b.title, lang, { numeric: true }));
/** All the files a folder holds, in its own folders too. */
function held(u, seen = new Set([u])) {
  return items.filter(i => i.folder === u).flatMap(i => i.kind === "folder" ? seen.has(i.uuid) ? [] : held(i.uuid, seen.add(i.uuid)) : i.file ? [i] : []);
}
/** The card an item is seen by: its own, or the one of a folder it is in. */
function anchor(u) {
  for (let n = 0; u && n < 64; n++) { if (place.has(u)) return u; u = byId(u)?.folder; }
  return null;
}
/** Selects an item, wherever it is. */
function go(u) {
  const a = anchor(u);
  if (!a) return;
  if (a !== u) reveal(a);
  if (a === u) reveal(u); else select(u);
}
/** What a folder holds, for the panel beside the graph. */
function folderParts(i) {
  if (i.kind !== "folder") return [];
  const list = inside_(i.uuid);
  return [heading(tr("Contenu")), ...list.length ? list.map(x => {
    const b = el("button", "other", icon(symbol(x), 13), el("span", "to", x.title), el("small", "", x.file ? size(x.file.size) : ""));
    b.firstChild.style.color = tint(x);
    b.onclick = () => x.file ? look_(x) : openDetails(x.uuid);
    return b;
  }) : [el("p", "soft", tr("Vide pour l'instant"))], writable ? action(tr("Ajouter des fichiers"), "", () => fill(i.uuid)) : ""];
}
async function fill(folder) {
  const paths = await invoke("pick_files", { images: false });
  if (paths.length) change(paths.map(path => ({ op: "add_file", path, folder })));
}

/** The large preview: the arrows go to the next file, Space or Escape closes it. Read into memory only. */
function look_(first) {
  const inv = current, files = page === "files" ? filesOf() : first.folder ? inside_(first.folder).filter(i => i.file) : cards.filter(i => i.file);
  if (!files.some(i => i.uuid === first.uuid)) files.unshift(first);
  let at = files.findIndex(i => i.uuid === first.uuid), url = null, source = false, turn = 0;
  const name = el("strong", ""), about = el("small", "soft"), body = el("div", "body"), mode = el("div", "modes");
  const before = tool("back", tr("Fichier précédent (←)"), () => step_(-1)), after = tool("next", tr("Fichier suivant (→)"), () => step_(1));
  const open = action(tr("Ouvrir"), "", () => openFile(files[at]).then(said));
  const save = action(tr("Exporter…"), "", () => exportFile(files[at]).then(said));
  open.title = OPENS;
  body.tabIndex = 0;
  name.dir = "auto";
  const forget = () => { if (url) URL.revokeObjectURL(url); url = null; };
  // the message is under this window: it is shown in it
  const told = el("p", "told");
  told.setAttribute("role", "status");
  function said() { if (!$("toast").hidden) { told.textContent = $("toast").textContent; $("toast").hidden = true; } }
  const none = why => {
    const b = action(tr("Ouvrir avec son app"), "main", open.onclick);
    b.title = OPENS;
    body.replaceChildren(el("div", "none", icon(lookOf(files[at].file)[0], 54), el("p", "soft", why), b));
  };
  function step_(d) { if (files[at + d]) { at += d; draw(); } }
  async function draw() {
    const i = files[at], f = i.file, kind = shownAs(f), mine = ++turn;
    name.textContent = f.name;
    about.textContent = `${size(f.size)} · ${tr("%lld sur %lld", at + 1, files.length)}`;
    before.disabled = !at;
    after.disabled = at === files.length - 1;
    told.textContent = "";
    mode.replaceChildren();
    body.className = "body";
    body.replaceChildren();
    forget();
    if (page === "files") chooseFile(i.uuid); else select(i.uuid);
    if (isCovered(i.uuid)) {
      const c = cover("button");
      c.type = "button";
      c.onclick = () => { uncover(i.uuid); draw(); body.focus({ focusVisible: false }); };
      body.classList.add("whole");
      return body.replaceChildren(c);
    }
    if (!kind || kind === "pdf" && !navigator.pdfViewerEnabled) return none(tr("Pas d'aperçu pour ce type de fichier."));
    try {
      const bytes = await invoke(kind === "image" ? "picture" : "content", { inv, item: i.uuid });
      if (mine !== turn) return;
      if (kind === "text") return written(new TextDecoder().decode(bytes), isMarkdown(f));
      url = URL.createObjectURL(new Blob([bytes], { type: kind === "pdf" ? "application/pdf" : kind === "video" ? videoType(f) : f.mime }));
      if (kind === "video") {
        const v = document.createElement("video"), ready = happens(v, "loadeddata");
        v.controls = true;
        // watched here only, not on another screen
        v.disableRemotePlayback = v.disablePictureInPicture = true;
        v.setAttribute("controlslist", "nodownload noremoteplayback");
        v.src = url;
        await ready;
        if (mine !== turn) return;
        body.classList.add("whole");
        body.replaceChildren(v);
        return v.play().catch(() => {});
      }
      if (kind === "pdf") {
        const page = el("iframe");
        page.title = f.name;
        page.src = url + "#navpanes=0";
        body.classList.add("whole");
        return body.replaceChildren(page);
      }
      const img = new Image();
      img.alt = f.name;
      img.src = url;
      await img.decode();
      if (mine === turn) { body.classList.add("whole"); body.replaceChildren(img); }
    } catch (e) {
      if (mine === turn) none(e?.code === "too_big" ? tr("Ce fichier est trop gros pour un aperçu.") : tr("Pas d'aperçu pour ce type de fichier."));
    }
  }
  function written(text, md) {
    const draw = () => {
      const e = md && !source ? markdown(text) : el("pre", "", text);
      e.dir = "auto";
      body.replaceChildren(e);
      body.scrollTop = 0;
      if (md) mode.replaceChildren(...[[tr("Mise en forme"), false], [tr("Code"), true]].map(([t, s]) => {
        const b = action(t, "chip" + (source === s ? " on" : ""), () => { source = s; draw(); });
        b.setAttribute("aria-pressed", source === s);
        return b;
      }));
    };
    draw();
  }
  const d = sheet("look", () => { turn++; forget(); body.replaceChildren(); board.focus(); },
    el("header", "", el("div", "", name, about), mode, el("div", "nav", before, after), open, save, closer(() => d.close())), told, body);
  d.addEventListener("keydown", e => {
    const way = { ArrowLeft: -1, ArrowRight: 1 }[e.key];
    if (way) { e.preventDefault(); e.stopPropagation(); step_(way); } else if (e.key === " " && !e.target.closest("button")) { e.preventDefault(); d.close(); }
  });
  draw();
  body.focus({ focusVisible: false });
}

// ── Markdown, drawn piece by piece: nothing in it is ever read as HTML ──
function markdown(source) {
  const out = el("article", "md"), lines = source.replace(/\r\n?/g, "\n").split("\n"), t = i => (lines[i] ?? "").trim();
  const item = /^(\s*)([-*+]|\d{1,9}[.)])\s+(.*)$/, rule = s => /^([-*_])(\s*\1){2,}$/.test(s), cells = s => s.replace(/^\||\|$/g, "").split("|").map(c => c.trim());
  const table = i => t(i).includes("|") && /^\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?$/.test(t(i + 1)) && t(i + 1).includes("-") && cells(t(i)).length === cells(t(i + 1)).length;
  const special = i => !t(i) || /^(#{1,6}\s|>|```|~~~)/.test(t(i)) || rule(t(i)) || item.test(lines[i]) || table(i);
  for (let i = 0; i < lines.length;) {
    const s = t(i), h = s.match(/^(#{1,6})\s+(.*?)\s*#*$/);
    if (!s) i++;
    else if (/^(```|~~~)/.test(s)) {
      const end = s.slice(0, 3), code = [];
      for (i++; i < lines.length && !t(i).startsWith(end); i++) code.push(lines[i]);
      i++;
      out.append(el("pre", "", code.join("\n")));
    } else if (h) { out.append(el("h" + h[1].length, "", ...inline(h[2]))); i++; } else if (rule(s)) { out.append(el("hr")); i++; } else if (s.startsWith(">")) {
      const q = [];
      for (; t(i).startsWith(">"); i++) q.push(t(i).replace(/^>\s?/, ""));
      out.append(el("blockquote", "", ...inline(q.join("\n"))));
    } else if (item.test(lines[i])) {
      const list = el("div", "list");
      for (; i < lines.length && item.test(lines[i]); i++) {
        const [, space, mark, words] = lines[i].match(item), li = el("div", "item", el("span", "bullet", /\d/.test(mark) ? mark : "•"), el("span", "", ...inline(words)));
        li.style.marginInlineStart = Math.min(8, Math.floor(space.replace(/\t/g, "    ").length / 2)) * 18 + "px";
        list.append(li);
      }
      out.append(list);
    } else if (table(i)) {
      const row = (n, tag) => el("tr", "", ...cells(t(n)).map(c => el(tag, "", ...inline(c)))), rows = [row(i, "th")];
      for (i += 2; t(i).includes("|"); i++) rows.push(row(i, "td"));
      out.append(el("div", "wide", el("table", "", ...rows)));
    } else {
      const p = [s];
      for (i++; i < lines.length && !special(i); i++) p.push(t(i));
      out.append(el("p", "", ...inline(p.join("\n"))));
    }
  }
  return out;
}
function inline(s) {
  const out = [], find = /`([^`\n]+)`|\*\*([^*\n]+)\*\*|__([^_\n]+)__|\*([^*\s][^*\n]*)\*|~~([^~\n]+)~~|!?\[([^\]\n]*)\]\(([^)\s]+)[^)\n]*\)/g;
  let from = 0;
  for (const m of s.matchAll(find)) {
    out.push(s.slice(from, m.index));
    from = m.index + m[0].length;
    if (m[1]) out.push(el("code", "", m[1]));
    else if (m[2] ?? m[3]) out.push(el("strong", "", m[2] ?? m[3]));
    else if (m[4]) out.push(el("em", "", m[4]));
    else if (m[5]) out.push(el("s", "", m[5]));
    else out.push(linked(m[6] || m[7], web(m[7])));
  }
  out.push(s.slice(from));
  return out;
}

// ── Finding ──
let hits = [], hit = 0;
/** Every word, in any order, without case or accents: in the cards, what they hold, and the notes drawn beside them. */
function search(query) {
  const words = plainText(query).split(/\s+/).filter(Boolean), has = s => { const p = plainText(s); return words.every(w => p.includes(w)); };
  if (!words.length) return [];
  const all = [];
  for (const i of items) {
    const a = anchor(i.uuid), facts = i.fields ?? [];
    if (a && has([i.title, typeName(i), i.text, i.url, i.source, i.file?.name, ...i.tags ?? [], ...facts.flatMap(f => [fieldName(f.name, facts), f.value])].filter(Boolean).join("\n"))) all.push({ item: i.uuid, ...place.get(a) });
  }
  for (const m of tree.marks) if (m.text && has(m.text)) all.push({ x: m.x + m.w / 2, y: m.y + m.h / 2 });
  return all.sort((a, b) => a.y - b.y || a.x - b.x);
}
function showHit() {
  const h = hits[hit], typed = $("query").value.trim();
  $("found").textContent = !typed ? "" : h ? `${(hit + 1).toLocaleString(lang)}/${hits.length.toLocaleString(lang)}` : tr("Rien trouvé");
  $("previous").disabled = $("following").disabled = !h;
  $("take").disabled = !hits.some(x => x.item);
  if (!h) return select(null);
  if (h.item) return go(h.item);
  select(null);
  look(h);
}
function moveHit(d) {
  // the project may have changed since
  const now = hits[hit], again = search($("query").value), same = again.findIndex(h => now && h.item === now.item && h.x === now.x && h.y === now.y);
  hits = again;
  if (!hits.length) hit = 0; else hit = ((same < 0 ? Math.min(hit, hits.length - 1) : same) + d + hits.length) % hits.length;
  showHit();
}
function openFind() {
  turn("graph");
  closePicker();
  $("find").hidden = false;
  $("search").classList.add("on");
  $("query").focus();
  $("query").select();
}
function closeFind() {
  if ($("find").hidden) return;
  $("find").hidden = true;
  $("query").value = $("found").textContent = "";
  hits = [];
  $("search").classList.remove("on");
  $("take").disabled = true;
  $("previous").disabled = $("following").disabled = true;
}
$("find").prepend(icon("finder", 14));
$("query").placeholder = tr("Trouver sur le graphe");
$("query").setAttribute("aria-label", tr("Trouver sur le graphe"));
$("query").oninput = () => { hits = search($("query").value); hit = 0; showHit(); };
$("find").onkeydown = e => {
  if (e.key === "Escape") { e.stopPropagation(); closeFind(); board.focus(); }
  if (e.key === "Enter" && e.target === $("query")) { e.preventDefault(); moveHit(e.shiftKey ? -1 : 1); }
};
button("previous", "up", tr("Résultat précédent"), () => moveHit(-1));
button("following", "down", tr("Résultat suivant"), () => moveHit(1));
button("unfind", "close", tr("Fermer"), () => { closeFind(); board.focus(); });
button("take", "cursorarrow", tr("Sélectionner les résultats"), () => { const l = hits.map(h => h.item && anchor(h.item)).filter(Boolean); closeFind(); board.focus(); select(null); pick(l); });
button("search", "finder", tr("Trouver sur le graphe"), () => $("find").hidden ? openFind() : closeFind());
$("previous").disabled = $("following").disabled = $("take").disabled = true;

/** The keys that change nothing. True: done with. */
function reading(e) {
  if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "f") { openFind(); return true; }
  if (e.key === " " && (e.target === board || e.target === $("files") || e.target === document.body || e.target.closest(".card, .shelf"))) {
    const i = byId(page === "files" ? fileHere() : e.target.closest(".card")?.dataset.id ?? selected);
    if (i?.file) { look_(i); return true; }
  }
  return false;
}
