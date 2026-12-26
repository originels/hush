// The cards of a project by date (TimelinePage.swift, on the Mac). It is made of the dates in their details, and
// keeps nothing of its own. What was not understood is shown as it was written, never guessed.

/** The dates as last read, and the cards shown. */
let dated = { inv: null, list: null }, datesOf = "all";
/** « 03/04/2021 », read in the language of the app, in the person's region when it has that language. */
const asWritten = (() => {
  const place_ = navigator.languages.find(l => l.toLowerCase().split("-")[0] === lang.split("-")[0]) ?? lang;
  const order = new Intl.DateTimeFormat(place_, { calendar: "gregory", day: "numeric", month: "numeric" }).formatToParts(new Date()).map(p => p.type);
  return { month_first: order.indexOf("month") < order.indexOf("day"), other_calendar: lang === "ar" || lang === "fa" };
})();
const yearOf = y => y.toLocaleString(lang, { useGrouping: false });
/** « 12 mars », « juin », or nothing when only the year is known. */
function inYear(d) {
  if (!d.month) return "";
  // the year is one of ours in every language
  return new Intl.DateTimeFormat(lang, { calendar: "gregory", timeZone: "UTC", month: "long", ...d.day ? { day: "numeric" } : {} }).format(new Date(Date.UTC(d.year, d.month - 1, d.day ?? 1)));
}
/** The day alone does not say all that was written: « vers 2019 », « 2019 – 2021 », an hour. */
const saysMore = d => d.unsure || d.about || d.period || d.hour != null;
/** As it was written, in one detail or in two. It keeps its own direction among the words around it. */
const asSaid = d => `\u2068${d.until ? `${d.value} – ${d.until[1]}` : d.value}\u2069`;
/** The name of its detail, or of both. */
const dateLabel = (d, i) => [d.field, d.until?.[0]].filter(Boolean).map(f => fieldName(f, i.fields ?? [])).join(" – ");
/** « 14:30:05 UTC », or as it was written when nothing says where. */
function atHour(d) {
  if (d.hour == null) return "";
  const two = n => n.toLocaleString(lang, { minimumIntegerDigits: 2 });
  return [d.hour, d.minute ?? 0, ...d.second == null ? [] : [d.second]].map(two).join(":") + (d.zone == null ? "" : " UTC");
}
const DATED = [
  ["all", tr("Tout"), () => true],
  ["accounts", tr("Comptes"), i => { const t = (i.entity_type ?? "").toLowerCase(); return i.kind === "entity" && (t === "pseudo" || brands.has(t) && !DATA.wallets.some(w => w.toLowerCase() === t)); }],
  ["people", tr("Personnes"), i => i.kind === "entity" && i.entity_type?.toLowerCase() === "personne"],
  ["files", tr("Fichiers"), i => !!i.file],
];
async function readDates() {
  const inv = current, list = await invoke("timeline", { inv, how: asWritten }).catch(e => { toast(wrong(e)); return []; });
  if (current !== inv) return;
  dated = { inv, list };
  const fresh = datesBefore?.sent && datesBefore.inv === inv ? list.filter(d => d.year != null && !datesBefore.keys.has(keyOf(d))) : [];
  if (fresh.length) {
    // what was just added is picked, among all the dates
    datesBefore = null;
    datesOf = "all";
    span = null;
    markedDates = new Set(fresh.map(keyOf));
  }
  showDates();
  if (fresh.length) document.querySelector("#times .moment.on")?.scrollIntoView({ block: "nearest" });
}
/** The dates there were when one began to be added. */
let datesBefore = null;
function startAdding() { datesBefore = { inv: current, keys: new Set((dated.list ?? []).map(keyOf)) }; }
/** « 15 juin 2021 14:30 », « 2019 → 2021 », « 2019 → », « ≈ 2019 »: a date as Hush understood it. */
function understood(d) {
  const arrow = document.documentElement.dir === "rtl" ? "←" : "→";
  const say = p => new Intl.DateTimeFormat(lang, { calendar: "gregory", timeZone: "UTC", year: "numeric", ...p.month ? { month: "long" } : {}, ...p.day ? { day: "numeric" } : {} }).format(new Date(Date.UTC(p.year, (p.month ?? 1) - 1, p.day ?? 1))) + (p.hour == null ? "" : ` ${atHour(p)}`);
  const text = !d.period ? say(d) : d.start == null ? `${arrow} ${say(d)}` : `${say(d)} ${arrow}${d.to ? ` ${say(d.to)}` : ""}`;
  return (d.about ? "≈ " : "") + text + ([d, d.to].some(p => p?.hour != null && p.zone == null) ? ` · ${tr("fuseau inconnu")}` : "");
}
function drawDates() { if (page === "times") readDates(); }
function openDated(i) { if (writable) editCard(i); else showSame({ project: current, item: i.uuid }); }
/** What floats over the drawing: the ways to another time, and across from the bar, which part of the dates is on
 *  screen, then the list of what starts there. A click on the first folds the second, or opens it again. */
const over = el("div", "layer"), said = el("div", "moves"), spanLine = el("button", "range"), starts = el("div", "dates"), dateList = el("aside", "float datelist", spanLine, starts);
let folded = false;
spanLine.type = "button";
spanLine.onclick = () => { folded = !folded; showSpan(); };
function showDates() {
  if (page !== "times") return;
  const box = $("times"), top = starts.scrollTop, held_ = box.contains(document.activeElement) && !chart.contains(document.activeElement) ? [...box.querySelectorAll("button:not(.event)")].indexOf(document.activeElement) : -1;
  const takes = DATED.find(([k]) => k === datesOf)[2], ready = dated.inv === current && dated.list;
  const all = (ready || []).filter(d => { const i = byId(d.item); return i && takes(i); }), seen = all.filter(d => d.year != null);
  const pills = el("div", "pills", ...DATED.map(([k, text]) => {
    const b = action(text, k === datesOf ? "pill on" : "pill", () => { if (k !== datesOf) span = null; datesOf = k; showDates(); });
    b.setAttribute("aria-pressed", k === datesOf);
    return b;
  }));
  const add = push("plus", tr("Ajouter une date"), "main", () => pickItem(tr("Choisis la carte à dater"), tr("Rien encore"), items,
    i => { startAdding(); editCard(i, i.kind, null, null, "Date"); }, ["calendar", tr("Nouvel événement"), tr("Ce qui s'est passé"), () => { startAdding(); editCard(null, "entity", null, null, "Date", "événement"); }]));
  add.title = tr("Choisis une carte, puis écris sa date");
  if (chart.dataset.inv !== current) { chart.dataset.inv = current; span = null; markedDates.clear(); }
  plotted = seen;
  // another project, or other dates, are read from their whole; the same ones stay where they were
  if (ready && seen.length) { cancelAnimationFrame(sliding); span = within(span ?? room()); }
  over.replaceChildren(el("div", "float choice", pills, writable ? add : ""), ...all.length ? [seen.length ? said : "", dateList] : !ready ? [] : [datesOf === "all" ? nothing("calendar", tr("Aucune date"), tr("Écris une date dans les détails d'une carte, comme une naissance ou la création d'un compte : elle se range ici toute seule.")) : nothing("calendar", tr("Rien trouvé"))]);
  box.replaceChildren(...seen.length ? [chart] : [], over);
  showSpan(all.filter(d => d.year == null));
  starts.scrollTop = top;
  if (held_ >= 0) box.querySelectorAll("button:not(.event)")[held_]?.focus({ preventScroll: true });
}
/** The dates that were not understood, as last read. */
let unread = [], listed = "";
/** The drawing, and what goes with the time it shows. */
function showSpan(lost) {
  if (lost) { unread = lost; listed = ""; }
  const [a, b] = span ?? [0, 0], here = plotted.filter(d => until(d) >= a && startOf(d) <= b), during = here.filter(d => startOf(d) < a), begun = here.filter(d => startOf(d) >= a);
  if (plotted.length) {
    const w = b - a, day = { day: "numeric", month: "long", year: "numeric" }, how = w > 3 * YEAR ? { year: "numeric" } : w > 50 * DAY ? { month: "long", year: "numeric" } : w > 2 * DAY ? day
      : { ...day, hour: "2-digit", minute: "2-digit", hourCycle: "h23", ...w < 900 ? { second: "2-digit" } : {} };
    const before = plotted.filter(d => until(d) < a), after = plotted.filter(d => startOf(d) > b), rtl = document.documentElement.dir === "rtl";
    const go = (text, act) => action(text, "pill", act), focus = said.contains(document.activeElement) ? [...said.querySelectorAll("button")].indexOf(document.activeElement) : -1;
    const less = tool("minus", tr("Réduire"), () => widen(3, 0.5, true)), more = tool("plus", tr("Agrandir"), () => widen(1 / 3, 0.5, true)), whole = el("button", "tool", tr("Tout voir"));
    whole.type = "button";
    whole.onclick = () => slide(room());
    spanLine.replaceChildren(el("span", "words", el("strong", "", tr("À l'écran : %lld sur %lld", here.length, plotted.length)), el("small", "", [`${inUTC(a, how)} ${rtl ? "←" : "→"} ${inUTC(b, how)}`, w < 4 * DAY ? tr("heures en UTC") : ""].filter(Boolean).join(" · "))), icon(folded ? "up" : "down", 13));
    spanLine.setAttribute("aria-expanded", !folded);
    said.replaceChildren(el("div", "", before.length ? go(`${rtl ? "→" : "←"} ${tr("%lld avant", before.length)}`, () => slide([fitting(before)[0], b])) : "", after.length ? go(`${tr("%lld après", after.length)} ${rtl ? "←" : "→"}`, () => slide([a, fitting(after)[1]])) : ""), el("div", "float bar", less, more, whole));
    if (focus >= 0) said.querySelectorAll("button")[focus]?.focus({ preventScroll: true });
  }
  // the list is made again only when it changes
  const now = JSON.stringify([during.map(keyOf), begun.map(keyOf), [...markedDates]]);
  if (now !== listed) listDates(during, begun);
  listed = now;
  spanLine.hidden = !plotted.length;
  starts.hidden = folded && !spanLine.hidden || !starts.childNodes.length;
  // over what the list takes now
  drawChart();
  if (detailed) seatDetails();
}
function listDates(during, begun) {
  const rows = begun.map((d, n) => {
    const i = byId(d.item), name = el("strong", "", i.title), when = el("span", "when", n && begun[n - 1].year === d.year ? "" : el("b", "", yearOf(d.year)), el("small", "", inYear(d)), d.hour == null ? "" : el("small", "", atHour(d)));
    const line = [typeName(i), dateLabel(d, i), saysMore(d) ? tr("écrit « %@ »", asSaid(d)) : !d.month ? tr("année seulement") : "", d.hour != null && d.zone == null ? tr("fuseau inconnu") : ""].filter(Boolean).join(" · ");
    const b = el("button", markedDates.has(keyOf(d)) ? "moment on" : "moment", when, el("i", d.about ? "about" : d.period ? "period" : ""), el("span", "what", el("span", "square", icon(symbol(i), 14)), el("span", "words", name, el("small", "", line))));
    name.dir = "auto";
    b.style.setProperty("--tint", tint(i));
    b.onclick = e => pickDates([d], e);
    b.oncontextmenu = e => dateMenu([d], e);
    return b;
  });
  const going = during.length ? el("div", "during", el("small", "", tr("En cours à ce moment-là")), ...during.map(d => {
    const b = action(byId(d.item).title, markedDates.has(keyOf(d)) ? "pill on" : "pill");
    b.onclick = e => pickDates([d], e);
    b.oncontextmenu = e => dateMenu([d], e);
    b.dir = "auto";
    b.title = asSaid(d);
    return b;
  })) : "";
  const misread = unread.length ? el("section", "misread", el("h3", "", icon("calendar", 14), tr("%lld dates n'ont pas été comprises", unread.length)), ...unread.map(d => {
    const i = byId(d.item), value = el("strong", "", d.value);
    value.dir = "auto";
    return el("div", "", el("span", "words", value, el("small", "", [i.title, dateLabel(d, i)].filter(Boolean).join(" · "))), writable ? action(tr("Corriger"), "", () => openDated(i)) : "");
  })) : "";
  const at = [...starts.querySelectorAll("button")].indexOf(document.activeElement);
  starts.replaceChildren(...[going, rows.length ? el("div", "moments", ...rows) : "", misread].filter(Boolean));
  if (at >= 0) starts.querySelectorAll("button")[at]?.focus({ preventScroll: true });
}
$("times").tabIndex = -1;
