// What is drawn on the graph beside the cards (strokes, texts, sticky notes, frames, shapes), and the small panel that
// changes a value on its card (GraphMarks.swift and ValuePanel, in GraphView.swift, on the Mac).

/** The tools that take the pointer over the whole graph, cards included. */
const DRAWS = ["pen", "marker", "text", "sticky", "area", "box", "oval"];
const hasWords = m => m.type !== "ink" && m.type !== "marker";
const markOn = id => world.querySelector(`.mark[data-id="${CSS.escape(id)}"]`);
/** The drawing chosen alone. */
const oneMark = () => writable && !selected && !picked.size && pickedMarks.size === 1 ? tree.marks.find(m => pickedMarks.has(m.id)) : null;
/** `z`: when it was drawn, in the Mac's seconds since 2001: the newest is on top. */
function fresh(type, x, y, w, h, more) {
  const id = [...crypto.getRandomValues(new Uint8Array(16))].map(b => b.toString(16).padStart(2, "0")).join("");
  return { id, type, x, y, w, h, ...more, z: Date.now() / 1000 - 978307200 };
}
/** The drawing under the pointer. A frame is held by its edge or its name: its inside is the graph. */
function markAt(x, y) {
  const o = board.getBoundingClientRect(), p = world_(x - o.left, y - o.top);
  for (const e of document.elementsFromPoint(x, y)) {
    if (e.closest(".card, [data-link]")) return null;
    const id = e.closest(".mark")?.dataset.id, m = id && tree.marks.find(m => m.id === id);
    if (!m) continue;
    if (m.type !== "area") return m;
    const edge = 5 / zoom, dx = p.x - m.x, dy = p.y - m.y;
    if (dx < edge || dy < edge || dx > m.w - edge || dy > m.h - edge || dx < 180 / zoom && dy < 28 / zoom) return m;
  }
  return null;
}
/** What moves with a drawing: a frame takes what is inside along. */
function along(m) {
  if (m.type !== "area") return [[], [m]];
  const holds = (x, y, w = 0, h = 0) => x >= m.x && y >= m.y && x + w <= m.x + m.w && y + h <= m.y + m.h;
  return [cards.map(c => c.uuid).filter(u => holds(place.get(u).x, place.get(u).y)), tree.marks.filter(o => o === m || holds(o.x, o.y, o.w, o.h))];
}
/** Seen at once, then kept by the vault. */
function putMarks(list) {
  for (const m of list) {
    const n = tree.marks.findIndex(o => o.id === m.id), old = markOn(m.id), now = mark(m);
    if (n < 0) tree.marks.push(m); else tree.marks[n] = m;
    if (old) old.replaceWith(now); else $(BEHIND.includes(m.type) ? "behind" : "front").append(now);
    now.classList.toggle("on", pickedMarks.has(m.id));
  }
  $("empty").hidden = true;
  placeGrip();
  return change([{ op: "board_put", elements: list }]);
}
function removeMarks(ids) {
  for (const id of ids) pickedMarks.delete(id);
  placeGrip();
  return change([{ op: "board_remove", ids }]);
}
function markMenu(m, x, y) {
  pick([], [m.id]);
  const colors = paints(m.color, color => { const { color: _, ...n } = tree.marks.find(o => o.id === m.id) ?? m; putMarks([color ? { ...n, color } : n]); });
  menu(x, y, [hasWords(m) ? [["pencil", tr("Modifier le texte"), () => writeMark(m)]] : [], [colors], [["trash", tr("Supprimer"), () => removeMarks([m.id]), { danger: true }]]],
    [{ ink: tr("Dessin"), marker: tr("Surligneur"), label: tr("Texte"), sticky: tr("Pense-bête"), area: tr("Cadre"), box: tr("Rectangle"), oval: tr("Ellipse") }[m.type]]);
}

// ── Drawing ──
/** What is being drawn, before it is one more element of the graph. */
function sketch(p) {
  const { at, points } = grab, e = $("sketch");
  e.setAttribute("class", using);
  if (using === "pen" || using === "marker") return e.setAttribute("d", smooth(points));
  if (using === "text" || using === "sticky") return;
  const x = Math.min(at.x, p.x), y = Math.min(at.y, p.y), w = Math.abs(p.x - at.x), h = Math.abs(p.y - at.y), a = `A${w / 2} ${h / 2} 0 0 1`, r = Math.min(18, w / 2, h / 2), c = `a${r} ${r} 0 0 1`;
  e.setAttribute("d", using === "oval" ? `M${x} ${y + h / 2}${a} ${x + w} ${y + h / 2}${a} ${x} ${y + h / 2}`
    : `M${x + r} ${y}h${w - 2 * r}${c} ${r} ${r}v${h - 2 * r}${c} ${-r} ${r}h${2 * r - w}${c} ${-r} ${-r}v${2 * r - h}${c} ${r} ${-r}`);
}
function sketching(e) {
  // the pointer goes faster than the screen is drawn
  const all = e.getCoalescedEvents?.() ?? [];
  for (const o of all.length ? all : [e]) {
    const p = inside(o), last = grab.points.at(-1);
    if (Math.hypot(p.x - last[0], p.y - last[1]) * zoom >= 2) grab.points.push([p.x, p.y]);
  }
  sketch(inside(e));
}
function drew(g, p) {
  $("sketch").removeAttribute("d");
  late = null;
  if (using === "pen" || using === "marker") {
    // the pen stays in hand
    const xs = g.points.map(q => q[0]), ys = g.points.map(q => q[1]), r = v => Math.round(v * 10) / 10, x = Math.min(...xs), y = Math.min(...ys);
    return void putMarks([fresh(using === "pen" ? "ink" : "marker", r(x), r(y), Math.max(1, r(Math.max(...xs) - x)), Math.max(1, r(Math.max(...ys) - y)), { points: g.points.map(q => [r(q[0] - x), r(q[1] - y)]) })]);
  }
  const type = using;
  if (type === "text" || type === "sticky") {
    use("select");
    return writeMark(type === "text" ? fresh("label", p.x, p.y - 11, 24, 22) : fresh("sticky", p.x - 90, p.y - 65, 180, 130));
  }
  const w = Math.abs(p.x - g.at.x), h = Math.abs(p.y - g.at.y);
  // hardly a drag: nothing was meant
  if (w * zoom <= 20 || h * zoom <= 20) return;
  const m = fresh(type, Math.min(g.at.x, p.x), Math.min(g.at.y, p.y), w, h);
  use("select");
  if (type === "area") return writeMark(m);
  putMarks([m]);
  pick([], [m.id]);
}

// ── Writing ──
/** The drawing whose text is being written, in a box over it. */
let scribe = null;
function dropWriting() {
  const s = scribe;
  scribe = null;
  s?.box.remove();
  if (s && markOn(s.m.id)) markOn(s.m.id).style.visibility = "";
  return s;
}
/** Enter or a click elsewhere keeps the text; Shift + Enter is a new line. */
function writeMark(m) {
  doneWriting();
  select(null);
  const box = el("div", `mark writing ${m.type}`, m.text ?? "");
  try { box.contentEditable = "plaintext-only"; } catch { box.contentEditable = "true"; }
  box.setAttribute("role", "textbox");
  box.setAttribute("aria-label", tr("Modifier le texte"));
  box.setAttribute("aria-multiline", m.type !== "area");
  box.spellcheck = false;
  box.dataset.prompt = m.type === "area" ? tr("Cadre") : "";
  Object.assign(box.style, { left: m.x + "px", top: m.y + "px" });
  if (m.type !== "label") Object.assign(box.style, { width: m.w + "px", height: m.h + "px" });
  box.style.setProperty("--tint", markTint(m));
  box.onkeydown = e => {
    e.stopPropagation();
    if (e.isComposing) return;
    if (e.key === "Escape" || e.key === "Enter" && (!e.shiftKey || m.type === "area")) { e.preventDefault(); doneWriting(); board.focus(); }
  };
  box.onblur = () => { if (scribe?.box === box) doneWriting(); };
  scribe = { m, box };
  if (markOn(m.id)) markOn(m.id).style.visibility = "hidden";
  world.append(box);
  $("empty").hidden = true;
  box.focus();
  const all = document.createRange();
  all.selectNodeContents(box);
  getSelection().removeAllRanges();
  getSelection().addRange(all);
}
/** An empty text or note goes away. */
function doneWriting() {
  if (!scribe) return;
  const text = scribe.box.innerText.replace(/\u00a0/g, " ").trim(), { m } = dropWriting(), kept = tree.marks.find(o => o.id === m.id);
  if (!text && !BEHIND.includes(m.type)) { $("empty").hidden = cards.length + tree.marks.length > 0; if (kept) removeMarks([m.id]); return; }
  if (kept && text === (kept.text ?? "")) return;
  const n = { ...kept ?? m, text };
  if (n.type === "label") {
    // a text is as large as what it says
    const e = mark(n);
    Object.assign(e.style, { width: "auto", height: "auto" });
    world.append(e);
    Object.assign(n, { w: Math.max(24, e.offsetWidth + 6), h: Math.max(22, e.offsetHeight + 2) });
    e.remove();
  }
  putMarks([n]);
}

// ── A value, on its card ──
/** How full a bar is: « 40 », « 40 % » or « 2/5 »; null for a value that is not a number. */
function partOf(v) {
  const n = v.replaceAll(",", ".").replaceAll("%", "").split("/").map(x => x.trim() ? Number(x) : NaN);
  if (n.length > 2 || !n.every(Number.isFinite) || n[1] <= 0) return null;
  return Math.min(1, Math.max(0, n[0] / (n[1] ?? 100)));
}
function leads(url) {
  const e = el("span", "leads", icon("upright", 8));
  e.dataset.open = url;
  e.title = `${tr("Ouvrir dans le navigateur")}\n${url}`;
  return e;
}
function unveil(n) {
  const e = el("span", "unveil", icon("eyeoff", 9), String(n));
  e.title = tr("Afficher les détails cachés");
  return e;
}
/** The steps that keep how the values of a card look; what is back to normal is not kept. */
function faceSteps(u, all) {
  const clean = Object.fromEntries(Object.entries(all).map(([n, f]) => [n, Object.fromEntries(Object.entries(f).filter(([, v]) => v))]).filter(([, f]) => Object.keys(f).length));
  tree.faces.set(u, clean);
  if (Object.keys(clean).length) return [{ op: "board_put", elements: [setting("faces", u, { faces: clean })] }];
  return tree.ids.has("faces" + u) ? [{ op: "board_remove", ids: [markOf("faces", u)] }] : [];
}
const unhide = u => change(faceSteps(u, Object.fromEntries(Object.entries(tree.faces.get(u) ?? {}).map(([n, f]) => [n, { ...f, hidden: false }]))));

let valued = null;
function closeValue() { if (!valued) return false; valued.box.remove(); valued = null; return true; }
/** `name`: the detail's; "" for the address of a link. */
const valueNow = (u, name) => { const i = byId(u); return (name ? i?.fields?.find(f => f.name === name)?.value : i?.url) ?? null; };
/** After the project was drawn again. */
function followValue() { if (valued && valueNow(valued.u, valued.name) === null) closeValue(); else placeValue(); }
/** Under the value; beside the card when there is no room there. */
function placeValue() {
  if (!valued) return;
  const { u, name, box } = valued, card = cardOf(u), over = $("over").getBoundingClientRect();
  if (!card) return void closeValue();
  const c = card.getBoundingClientRect(), v = [...card.querySelectorAll("[data-value]")].find(e => e.dataset.value === name)?.getBoundingClientRect() ?? c;
  const w = box.offsetWidth, { l, r } = lanes(), low = Math.max(8, over.height - box.offsetHeight - 8), under = v.bottom - over.top + 6;
  const right = c.right - over.left + 14, beside = right + w + 8 <= over.width - r ? right : c.left - over.left - w - 14, x = under <= low ? c.right - over.left - 45 * zoom : beside;
  box.style.left = Math.max(l + 8, Math.min(x, over.width - r - w - 8)) + "px";
  box.style.top = Math.max(8, Math.min(under, low)) + "px";
}
function openValue(u, name) {
  closeValue();
  const i = byId(u), was = valueNow(u, name);
  if (was === null) return;
  const label = name ? fieldName(name, i.fields ?? []) : tr("Lien"), value = el("input"), title = el("input"), past_ = el("div", "before"), more = el("div", "looks"), face = () => tree.faces.get(u)?.[name] ?? {};
  const set = f => faceSteps(u, { ...tree.faces.get(u), [name]: f }), done = () => { closeValue(); board.focus(); };
  // the place of the link among the details goes with their list
  const fields = list => ({ fields: list.map(f => ({ name: f.name, value: f.value })), ...i.url_at != null ? { url_at: i.url_at } : {} });
  const write = v => ({ op: "update", item: u, patch: name ? fields(byId(u).fields.map(f => f.name === name ? { ...f, value: v } : f)) : { url: v } });
  const remove = () => {
    const steps = face() && Object.keys(face()).length ? set({}) : [], list = byId(u).fields ?? [], at = list.findIndex(f => f.name === name);
    const patch = name ? fields(list.filter(f => f.name !== name)) : { url: null };
    if (name && patch.url_at > at) patch.url_at--;
    done();
    change([...steps, { op: "update", item: u, patch }]);
  };
  const save = () => {
    const v = value.value.trim(), n = title.value.trim(), steps = [];
    if (!v) return;
    if (n !== (face().name ?? "")) steps.push(...set({ ...face(), name: n }));
    if (v !== was) steps.push(write(v));
    done();
    if (steps.length) change(steps);
  };
  const ok = action(tr("Enregistrer"), "main", save), opened = el("button", "button turn"), restyle = f => { change(set(f)); looks(); };
  for (const b of [value, title]) {
    Object.assign(b, { autocomplete: "off", spellcheck: false, dir: "auto", maxLength: b === title ? 60 : 4000 });
    b.onkeydown = e => {
      e.stopPropagation();
      if (e.isComposing) return;
      if (e.key === "Enter") { e.preventDefault(); save(); }
      if (e.key === "Escape") { e.preventDefault(); done(); }
    };
  }
  value.value = was;
  value.setAttribute("aria-label", label);
  value.oninput = () => { ok.disabled = !value.value.trim(); };
  Object.assign(title, { value: face().name ?? "", placeholder: label });
  title.setAttribute("aria-label", tr("Nom sur cette carte"));
  let copied_ = false;
  // an IP address that is only a detail can have a card of its own
  const ipCard = name && !["ip"].includes((i.entity_type ?? "").toLowerCase()) && !face().masked && ipOf(was) && (() => { done(); const at = free(); change([{ op: "add", kind: "entity", x: at.x, y: at.y, from: u, patch: { title: was.trim(), entity_type: "ip", fields: ipDetails(was), tags: [] } }]).then(made => made?.length && select(made[0])); });
  /** How the value looks on this card: applied at once, the name with Save. */
  function looks() {
    const f = face(), option = (symbol, text, on, act) => { const b = el("button", on ? "on" : "", icon(symbol, 13), el("span", "", text)); b.setAttribute("aria-pressed", !!on); b.onclick = act; return b; };
    const colors = Object.entries({ amber: tr("Ambre"), green: tr("Vert"), blue: tr("Bleu"), pink: tr("Rose"), red: tr("Rouge") }).map(([c, t]) => {
      const b = el("button", f.color === c ? "on" : "");
      b.style.setProperty("--own", FACES[c]);
      b.title = t;
      b.setAttribute("aria-label", t);
      b.setAttribute("aria-pressed", f.color === c);
      b.onclick = () => restyle({ ...face(), color: f.color === c ? null : c });
      return b;
    });
    const styles = [[null, tr("Texte")], ["badge", tr("Badge")], ["large", tr("Grand")], ["code", tr("Code")], ["bar", tr("Barre")]].map(([s, t]) => {
      const on = (f.style ?? null) === s, b = el("button", on ? "on" : "", t);
      b.setAttribute("aria-pressed", on);
      b.onclick = () => restyle({ ...face(), style: s });
      return b;
    });
    const copyIt = option(copied_ ? "check" : "copy", tr("Copier"), false, async () => { copied_ = true; looks(); try { await navigator.clipboard.writeText(was); } catch { copy(was, tr("Copié")); } });
    more.replaceChildren(el("label", "", el("span", "", tr("Nom sur cette carte")), title), el("div", "tints", el("span", "", tr("Couleur")), ...colors), el("div", "styles", ...styles),
      el("div", "options", copyIt, ...ipCard ? [option("network", tr("Créer la carte de cette IP"), false, ipCard)] : [], option("star", tr("Point clé"), f.key, () => restyle({ ...face(), key: !f.key })), option("mask", tr("Masquer la valeur"), f.masked, () => restyle({ ...face(), masked: !f.masked })),
        option("eyeoff", tr("Cacher sur la carte"), false, () => { const steps = set({ ...face(), hidden: true }); done(); change(steps); })));
  }
  const unfold = on => { more.hidden = !on; opened.classList.toggle("on", on); opened.setAttribute("aria-expanded", on); opened.replaceChildren(el("span", "", tr("Plus")), icon(on ? "up" : "down", 10)); placeValue(); };
  opened.onclick = () => unfold(more.hidden);
  looks();
  const box = el("div", "valuing float", el("div", "main_", el("small", "", label), value, past_, more), el("footer", "", push("trash", tr("Supprimer"), "danger", remove), opened, el("span", "gap"), ok));
  $("over").append(box);
  valued = { u, name, box };
  unfold(false);
  value.focus();
  value.select();
  if (name && !ipCard && /^[\d.]+$|:.*:/.test(was.trim()) && !knownIPs.has(was.trim())) lookIPs([was]).then(() => { if (valued?.box === box && ipOf(was)) openValue(u, name); });
  invoke("value_history", { inv: current, item: u, name: name || null }).then(h => {
    if (!h || valued?.box !== box) return;
    // each part keeps its own direction
    const said = el("p", "", tr("Avant : %@ · %@, %@", ...[h.before ?? "—", h.author, day(h.date)].map(t => `\u2068${t}\u2069`)));
    said.dir = "auto";
    past_.append(said, action(tr("Annuler cette modification"), "link", () => { if (h.before === null) return remove(); done(); change([write(h.before)]); }));
    placeValue();
  }).catch(() => {});
}
