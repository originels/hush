// The dates of a project laid out over time, on the whole page (TimelineChart.swift, on the Mac: the same rules, the
// same sizes). A card stands at its date; the line under it says how long it lasts, whole or dashed when it is not
// exact. It goes from all the dates at once down to ten seconds. Times are in seconds since 1970, in UTC.

const HOUR = 3600, DAY = 24 * HOUR, YEAR = 365.25 * DAY;
/** The least time shown, the height of a card and of a line of cards, and how close two dates become one. */
const LEAST_TIME = 10, CARD_H = 40, LINE_H = 57, CLOSE = 26;
/** The time on screen, once there is one, the dates shown, and those picked: « card detail ». */
let span = null, plotted = [], markedDates = new Set(), sliding = 0, slid = false;
const chart = el("section", "chart"), plot = el("div", "plot"), axis = el("div", "axis");
plot.tabIndex = 0;
plot.setAttribute("role", "group");
plot.setAttribute("aria-label", tr("Chronologie"));
chart.append(axis, plot);

const keyOf = d => `${d.item} ${d.field ?? ""}`;
const inUTC = (t, how) => new Intl.DateTimeFormat(lang, { calendar: "gregory", timeZone: "UTC", ...how }).format(new Date(t * 1000));
/** Where a date starts and ends: since the beginning, or until now, when nothing says it. */
const startOf = d => d.start ?? -Infinity;
const until = d => d.end ?? Math.max(Date.now() / 1000, d.start + DAY);
/** All the dates, with a little room around them. */
function room() {
  const ends = plotted.flatMap(d => [d.start ?? d.end - 1, until(d)]), a = Math.min(...ends), b = Math.max(...ends);
  const fitting = Math.max((b - a) * (plotted.length > 1 ? 0.08 : 1), LEAST_TIME);
  return [a - fitting, b + fitting];
}
/** The nearest time that can be shown: never further than all the dates, never closer than the least. */
function within([a, b]) {
  const [x, y] = room(), w = Math.min(y - x, Math.max(LEAST_TIME, b - a)), start = Math.min(y - w, Math.max(x, (a + b - w) / 2));
  return [start, start + w];
}
function lookAt(to) { cancelAnimationFrame(sliding); span = within(to); showSpan(); }
/** The same, smoothly: each step is as much closer as the one before. */
function slide(to) {
  const [a, b] = span, [x, y] = within(to), w = b - a, less = w - (y - x), t0 = performance.now();
  if (matchMedia("(prefers-reduced-motion: reduce)").matches) return lookAt([x, y]);
  cancelAnimationFrame(sliding);
  const step = now => {
    const t = Math.min(1, Math.max(0, (now - t0) / 280)), k = 1 - (1 - t) ** 3;
    const done = Math.abs(less) < w * 0.001 ? k : (w - w * ((y - x) / w) ** k) / less;
    span = k === 1 ? [x, y] : [a + (x - a) * done, b + (y - b) * done];
    showSpan();
    if (t < 1) sliding = requestAnimationFrame(step);
  };
  sliding = requestAnimationFrame(step);
}
/** `k` times as much time, around this part of the width. */
function widen(k, at = 0.5, smooth = false) {
  const w = span[1] - span[0], [x, y] = room(), n = Math.min(y - x, Math.max(LEAST_TIME, w * k)), a = span[0] + (w - n) * at;
  (smooth ? slide : lookAt)([a, a + n]);
}
function fitting(dates) {
  const a = Math.min(...dates.map(d => d.start ?? d.end - 1)), b = Math.max(...dates.map(until)), more = Math.max((b - a) * 0.12, 2);
  return within([a - more, b + more]);
}

/** The marks of the axis: a step of years, months, days, hours, minutes or seconds, the closest that are not too close. */
const STEPS = [["y", 1000], ["y", 500], ["y", 200], ["y", 100], ["y", 50], ["y", 20], ["y", 10], ["y", 5], ["y", 2], ["y", 1], ["m", 6], ["m", 3], ["m", 1], ["d", 14], ["d", 7], ["d", 2], ["d", 1],
  ["s", 12 * HOUR], ["s", 6 * HOUR], ["s", 3 * HOUR], ["s", HOUR], ["s", 1800], ["s", 600], ["s", 300], ["s", 60], ["s", 30], ["s", 15], ["s", 5], ["s", 1]];
const LASTS = { y: YEAR, m: YEAR / 12, d: DAY, s: 1 };
function marks(width, [a, b]) {
  const fits = STEPS.filter(([u, n]) => n * LASTS[u] * width / (b - a) >= 46), [u, n] = fits.at(-1) ?? STEPS[0], all = [];
  const at = (y, m = 0, d = 1) => { const t = new Date(Date.UTC(2000, m, d)); t.setUTCFullYear(y + Math.floor(m / 12), m % 12, d); return t / 1000; };
  const first = new Date(a * 1000), y0 = first.getUTCFullYear();
  if (u === "y") for (let y = Math.floor(y0 / n) * n; at(y) <= b; y += n) all.push(at(y));
  else if (u === "m") for (let m = 0; at(y0, m) <= b; m += n) all.push(at(y0, m));
  // days start again with each month, and the last ones are left out rather than too close to the next
  else if (u === "d" && n > 1) for (let m = first.getUTCMonth(); at(y0, m) <= b; m++) for (let d = 1; d + n / 2 <= 30; d += n) all.push(at(y0, m) + (d - 1) * DAY);
  else for (let t = Math.floor(a / (n * LASTS[u])) * n * LASTS[u]; t <= b; t += n * LASTS[u]) all.push(t);
  return all.filter(t => t >= a && t <= b).map(t => {
    const d = new Date(t * 1000), day = t % DAY === 0, year = day && d.getUTCMonth() === 0 && d.getUTCDate() === 1;
    const how = u === "y" || u === "m" && year ? { year: "numeric" } : u === "m" ? { month: "short" } : u === "d" || day ? { day: "numeric", month: "short" }
      : { hour: "2-digit", minute: "2-digit", hourCycle: "h23", ...n < 60 ? { second: "2-digit" } : {} };
    return { t, text: inUTC(t, how), big: u === "y" || u === "m" && year || u === "s" && (day || n < HOUR && t % (n < 60 ? 60 : HOUR) === 0) };
  });
}

const pen = document.createElement("canvas").getContext("2d"), wide = new Map();
function widthOf(text, bold) {
  const k = (bold ? "b" : "n") + text;
  if (!wide.has(k)) {
    if (wide.size > 4000) wide.clear();
    pen.font = `${bold ? 600 : 400} 12.5px ${getComputedStyle(document.body).fontFamily}`;
    wide.set(k, Math.ceil(pen.measureText(text).width) + 1);
  }
  return wide.get(k);
}
/** « 15 juin 2021 – 11 janv. 2022 » */
function between(a, b) {
  const how = b - a > 330 * DAY ? { year: "numeric" } : b - a < 2 * DAY ? { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit", hourCycle: "h23" } : { day: "numeric", month: "short", year: "numeric" };
  const [x, y] = [inUTC(a, how), inUTC(b, how)];
  return x === y ? x : `${x} – ${y}`;
}
/** What the bar hides before the time on screen, and the width it leaves: time goes on behind it. */
function clearOf(width) {
  const { l, r } = lanes();
  return { before: document.documentElement.dir === "rtl" ? r : l, clear: Math.max(1, width - l - r) };
}
/** Where each card goes. `brief`: without what is written after the name. */
function laidOut(width, [a, b], brief) {
  const { before, clear } = clearOf(width), edge = before + clear - 6, x = t => (t - a) / (b - a) * width, found = [], cards = [], lines = [];
  for (const d of plotted) {
    if (until(d) < a || startOf(d) > b) continue;
    const [p, q] = [Math.max(x(startOf(d)), -1e5), Math.min(x(until(d)), 1e5)];
    found.push(q - p > 14 ? { p, q, dates: [d], lasts: true } : { p: (p + q) / 2, q: (p + q) / 2, dates: [d] });
  }
  found.sort((m, n) => m.p - n.p);
  let last = null;
  for (const m of found) {
    if (!m.lasts) {
      if (last && m.p - last.p < CLOSE) { last.dates.push(...m.dates); continue; }
      last = m;
    }
    cards.push(m);
  }
  for (const c of cards) {
    const d = c.dates[0], i = byId(d.item), many = c.dates.length > 1;
    c.icons = many ? [...new Set(c.dates.map(d => symbol(byId(d.item))))].slice(0, 3) : [symbol(i)];
    c.name = many ? tr("%lld dates", c.dates.length) : i.title;
    c.about = brief ? "" : many ? between(Math.min(...c.dates.map(startOf)), Math.max(...c.dates.map(startOf))) : [!d.until && dateLabel(d, i), asSaid(d)].filter(Boolean).join(" · ");
    c.label = c.icons.length * 21 + Math.min(widthOf(c.name, true), 180) + 20;
    c.w = c.label + 8 + (c.about ? Math.min(widthOf(c.about), 280) + 22 : 0);
    // near the end, a card stands before its date
    c.x = c.lasts ? Math.max(c.p, before + 10) : c.p;
    if (c.x + c.w > edge) c.x = Math.max(before + 4, c.lasts ? edge - c.w : c.p - c.w);
    const start = Math.min(c.x, c.lasts ? Math.max(c.p, 0) : c.x) - 5, end = Math.max(c.x + c.w, c.lasts ? Math.min(c.q, width) : 0) + 5;
    c.line = lines.findIndex(l => l.every(([s, e]) => end <= s || start >= e));
    if (c.line < 0) c.line = lines.push([]) - 1;
    lines[c.line].push([start, end]);
  }
  return { cards, lines: Math.max(1, lines.length) };
}

const px = (e, at) => { for (const k in at) e.style[k] = at[k] + "px"; return e; };
function drawChart() {
  if (!span || !chart.isConnected) return;
  const width = plot.clientWidth, held = plot.contains(document.activeElement) && document.activeElement.dataset.key, top = plot.scrollTop;
  // the time of the whole width
  const { before, clear } = clearOf(width), one = (span[1] - span[0]) / clear, wide = [span[0] - before * one, span[1] + (width - before - clear) * one];
  let all = laidOut(width, wide, false);
  if (all.lines > 6) all = laidOut(width, wide, true);
  const height = all.lines * LINE_H + 14, ticks = marks(width, wide), x = t => (t - wide[0]) / (wide[1] - wide[0]) * width;
  // the last cards can be brought over the list
  const field = px(el("div", "field"), { height: Math.max(height + dateList.offsetHeight + 20, plot.clientHeight) });
  field.append(...ticks.map(m => px(el("i", m.big ? "big" : ""), { insetInlineStart: x(m.t) })));
  for (const c of all.cards) {
    const y = 14 + c.line * LINE_H, name = el("b", "", c.name), label = el("span", "label", ...c.icons.map(s => icon(s, 15)), name), d = c.dates[0];
    name.dir = "auto";
    px(label, { width: c.label });
    const about = c.about && el("small", "", c.about), b = px(el("button", c.dates.some(d => markedDates.has(keyOf(d))) ? "event on" : "event", label, about), { insetInlineStart: c.x, top: y, width: c.w, height: CARD_H });
    if (about) about.dir = "auto";
    b.type = "button";
    b.dataset.key = keyOf(d);
    b.title = c.dates.slice(0, 12).map(d => `${byId(d.item).title} · ${asSaid(d)}`).join("\n") + (c.dates.length > 12 ? "\n…" : "");
    b.onclick = e => { if (!slid) pickDates(c.dates, e); };
    b.oncontextmenu = e => dateMenu(c.dates, e);
    b.onpointerenter = b.onfocus = () => light(Math.max(startOf(d), wide[0]));
    b.onpointerleave = b.onblur = () => light(null);
    const s = Math.max(c.p, -9), e = Math.min(c.q, width + 9);
    const sure = d.period && !d.about || d.end - d.start <= 1;
    field.append(b, c.lasts ? px(el("s", sure ? "" : "about"), { insetInlineStart: s, top: y + CARD_H + 6, width: e - s }) : px(el("s", "dot"), { insetInlineStart: Math.max(4, Math.min(width - 4, c.p)) - 3.5, top: y + CARD_H + 4 }));
  }
  plot.replaceChildren(field);
  plot.scrollTop = top;
  if (held) [...plot.querySelectorAll(".event")].find(e => e.dataset.key === held)?.focus({ preventScroll: true });
  // the years first, then what fits between them
  const put = [], named = new Set();
  for (const big of [true, false]) for (const m of ticks) if (m.big === big && x(m.t) > 24 && x(m.t) < width - 24 && put.every(p => Math.abs(p - x(m.t)) >= (big ? 48 : 72))) { put.push(x(m.t)); named.add(m); }
  axis.replaceChildren(...ticks.map(m => { const e = px(el("span", m.big ? "big" : "", el("i"), named.has(m) ? m.text : ""), { insetInlineStart: x(m.t) }); e.dataset.t = m.t; return e; }));
}
/** The mark nearest to the card under the pointer. */
function light(t) {
  const all = [...axis.children];
  for (const e of all) e.classList.remove("lit");
  if (t != null) all.sort((a, b) => Math.abs(a.dataset.t - t) - Math.abs(b.dataset.t - t))[0]?.classList.add("lit");
}
/** Several dates: closer, until they come apart. One: its card, as on the graph. */
function pickDates(dates, e) {
  if (dates.length > 1) {
    const to = fitting(dates);
    if ((to[1] - to[0]) < (span[1] - span[0]) * 0.98) return slide(to);
  }
  markDates(dates);
  if (dates.length === 1) clickCard(byId(dates[0].item), e);
}
function markDates(dates) {
  markedDates = new Set(dates.map(keyOf));
  if (dates.length > 1) folded = false;
  showSpan();
  document.querySelector("#times .moment.on")?.scrollIntoView({ block: "nearest" });
}
/** The menu of a card. Several dates: they are shown in the list, where each has its own. */
function dateMenu(dates, e) {
  // with the keyboard, the menu key gives no place
  const r = e.currentTarget.getBoundingClientRect(), x = e.clientX || r.left + 20, y = e.clientY || r.top + 20;
  markDates(dates);
  if (dates.length === 1) cardMenu(byId(dates[0].item), x, y);
}

/** Which part of the time on screen is under the pointer. */
const part = e => { const r = plot.getBoundingClientRect(), { before, clear } = clearOf(r.width); return ((document.documentElement.dir === "rtl" ? r.right - e.clientX : e.clientX - r.left) - before) / clear; };
const ahead = () => document.documentElement.dir === "rtl" ? -1 : 1;
chart.addEventListener("wheel", e => {
  e.preventDefault();
  const unit = e.deltaMode ? 33 : 1, dx = e.deltaX * unit, dy = e.deltaY * unit;
  if (Math.abs(dx) > Math.abs(dy)) {
    const more = dx * ahead() / clearOf(plot.clientWidth).clear * (span[1] - span[0]);
    lookAt([span[0] + more, span[1] + more]);
  // two fingers that come closer or go apart arrive as small turns of the wheel, with Ctrl
  } else widen(Math.exp(Math.max(-160, Math.min(160, e.ctrlKey ? dy * 2.5 : dy)) * 0.004), part(e));
}, { passive: false });
chart.addEventListener("pointerdown", e => {
  slid = false;
  if (e.button) return;
  const [a, b] = span, x = e.clientX, y = e.clientY, top = plot.scrollTop;
  const move = e => {
    if (!slid && Math.hypot(e.clientX - x, e.clientY - y) < 5) return;
    slid = true;
    chart.classList.add("held");
    const more = (x - e.clientX) * ahead() / clearOf(plot.clientWidth).clear * (b - a);
    lookAt([a + more, b + more]);
    plot.scrollTop = top + y - e.clientY;
  };
  const drop = () => { removeEventListener("pointermove", move); chart.classList.remove("held"); };
  addEventListener("pointermove", move);
  addEventListener("pointerup", drop, { once: true });
  addEventListener("pointercancel", drop, { once: true });
});
chart.addEventListener("dblclick", e => { if (!e.target.closest(".event")) widen(0.12, part(e), true); });
plot.addEventListener("keydown", e => {
  const more = { ArrowRight: ahead(), ArrowLeft: -ahead() }[e.key];
  if (e.ctrlKey || e.altKey || e.metaKey) return;
  if (more) lookAt(span.map(t => t + more * 0.12 * (span[1] - span[0])));
  else if (e.key === "+" || e.key === "=") widen(0.6);
  else if (e.key === "-") widen(1.6);
  else return;
  e.preventDefault();
});
new ResizeObserver(() => drawChart()).observe(chart);
