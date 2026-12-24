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
  showDates();
}
function drawDates() { if (page === "times") readDates(); }
function openDated(i) { if (writable) editCard(i); else showSame({ project: current, item: i.uuid }); }
function showDates() {
  if (page !== "times") return;
  const box = $("times"), top = box.scrollTop, held_ = box.contains(document.activeElement) ? [...box.querySelectorAll("button")].indexOf(document.activeElement) : -1;
  const takes = DATED.find(([k]) => k === datesOf)[2], ready = dated.inv === current && dated.list;
  const all = (ready || []).map(d => [d, byId(d.item)]).filter(([, i]) => i && takes(i)), seen = all.filter(([d]) => d.year != null), unread = all.filter(([d]) => d.year == null);
  const years = seen.map(([d]) => d.year), first = years[0], last = years.at(-1);
  const about = !years.length ? called : first === last ? `${tr("%lld dates", years.length)} · ${yearOf(first)}` : tr("%lld dates, de %@ à %@", years.length, yearOf(first), yearOf(last));
  const pills = el("div", "pills", ...DATED.map(([k, text]) => {
    const b = action(text, k === datesOf ? "pill on" : "pill", () => { datesOf = k; showDates(); });
    b.setAttribute("aria-pressed", k === datesOf);
    return b;
  }));
  const add = push("plus", tr("Ajouter une date"), "main", () => pickItem(tr("Choisis la carte à dater"), tr("Rien encore"), items, i => editCard(i, i.kind, null, null, "Date")));
  add.title = tr("Choisis une carte, puis écris sa date");
  const label = (d, i) => d.field && fieldName(d.field, i.fields ?? []);
  const rows = seen.map(([d, i], n) => {
    const name = el("strong", "", i.title), when = el("span", "when", n && years[n - 1] === d.year ? "" : el("b", "", yearOf(d.year)), el("small", "", inYear(d)));
    const line = [typeName(i), label(d, i), !d.month ? tr("année seulement") : d.unsure ? tr("écrit « %@ »", d.value) : ""].filter(Boolean).join(" · ");
    const b = el("button", "moment", when, el("i"), el("span", "what", el("span", "square", icon(symbol(i), 14)), el("span", "words", name, el("small", "", line))));
    name.dir = "auto";
    b.style.setProperty("--tint", tint(i));
    b.onclick = () => openDated(i);
    return b;
  });
  const misread = unread.length ? el("section", "misread", el("h3", "", icon("calendar", 14), tr("%lld dates n'ont pas été comprises", unread.length)), ...unread.map(([d, i]) => {
    const value = el("strong", "", d.value);
    value.dir = "auto";
    return el("div", "", el("span", "words", value, el("small", "", [i.title, label(d, i)].filter(Boolean).join(" · "))), writable ? action(tr("Corriger"), "", () => openDated(i)) : "");
  })) : "";
  box.replaceChildren(hero(tr("Frise"), about, pills, writable ? add : ""), ...all.length ? [el("div", "moments", ...rows), misread] : !ready ? [] : [datesOf === "all" ? nothing("calendar", tr("Aucune date"), tr("Écris une date dans les détails d'une carte, comme une naissance ou la création d'un compte : elle se range ici toute seule.")) : nothing("calendar", tr("Rien trouvé"))]);
  box.scrollTop = top;
  if (held_ >= 0) box.querySelectorAll("button")[held_]?.focus({ preventScroll: true });
}
$("times").tabIndex = -1;
