// The Hush site: a small Hush to try, the .hush drawing builds as you scroll, the commands type themselves,
// and the version comes from GitHub. Without this script everything simply shows, finished.
const calm = matchMedia("(prefers-reduced-motion: reduce)");
const wide = matchMedia("(min-width: 900px)");

// The app: its sidebar opens the same panels as the real one.
const app = document.getElementById("app");
const one = selector => app.querySelector(selector);
const all = selector => [...app.querySelectorAll(selector)];
const side = one(".side");
const toast = one(".toast");
let toastEnd;

function say(text) {
  toast.textContent = text;
  toast.hidden = false;
  clearTimeout(toastEnd);
  toastEnd = setTimeout(() => { toast.hidden = true; }, 3500);
}

function panel(name) {
  all(".panel").forEach(p => { p.hidden = p.id !== "p-" + name; });
  all(".side .row").forEach(r => r.classList.toggle("lit", r.dataset.open === name));
  side.classList.toggle("open", Boolean(name));
  // the panel stands on the sidebar's bottom edge
  app.style.setProperty("--foot", (app.clientHeight - side.offsetHeight) / 2 + "px");
}

function page(name) {
  one("#v-files").hidden = name !== "files";
  one("#v-home").hidden = name !== "home";
  side.hidden = name === "home";
  all(".side .row").forEach(r => r.classList.toggle("on", r.dataset.open === name));
  panel(null);
}

const badge = (name, n) => { one(`[data-badge="${name}"]`).textContent = n || ""; };

const acts = {
  real: () => say(app.dataset.real),
  home: () => page("home"),
  graph: () => page("graph"),
  merge: () => { one("[data-offer]").hidden = true; say(app.dataset.merged); },
  tor: () => app.classList.toggle("off"),
  recover() {
    one("[data-trashed]").hidden = one("[data-full]").hidden = true;
    one("[data-empty]").hidden = false;
    badge("trash", 0);
    const note = one('[data-node="note"]');
    note.removeAttribute("hidden");
    note.style.display = "";
  },
  letin() { acts.refuse(); all("[data-joined]").forEach(e => { e.hidden = false; }); badge("members", 4); },
  refuse() { all("[data-wait]").forEach(e => { e.hidden = true; }); one('[data-open="members"]').classList.remove("alert"); },
};

app.addEventListener("click", event => {
  const button = event.target.closest("button");
  if (button?.dataset.act) return acts[button.dataset.act]();
  if (button?.dataset.tab) {
    all("[data-tab]").forEach(t => t.setAttribute("aria-selected", t === button));
    all("[data-pane]").forEach(p => { p.hidden = p.dataset.pane !== button.dataset.tab; });
    return;
  }
  const name = button?.dataset.open;
  if (name === "graph" || name === "files") return page(name);
  if (name) return panel(button.classList.contains("lit") ? null : name);
  if (!event.target.closest(".panel, .side")) panel(null);
});
app.addEventListener("keydown", event => { if (event.key === "Escape") panel(null); });

// The cards of the board, and the links that follow them.
const board = one(".board > svg");
const cards = Object.fromEntries(all("[data-node]").map(node => {
  const [, x, y] = node.firstElementChild.getAttribute("transform").match(/translate\(([\d.]+) ([\d.]+)\)/).map(Number);
  const box = node.querySelector("rect");
  return [node.dataset.node, { node, x, y, x0: x, y0: y, w: box.getAttribute("width") * 1.1455, h: box.getAttribute("height") * 1.1455 }];
}));
const labels = all(".board text.plug");
const plugs = all(".board path.plug");
const links = all("[data-to]").map((line, i) => ({ line, to: cards[line.dataset.to], plug: plugs[i], label: labels[i], tint: one("#e" + i) }));
const small = all(".board g[fill-opacity] rect");
const minis = { nook: small[0], tumble: small[1], originels: small[2], domain: small[3], hush: small[4], file: one('.board rect[fill="#a78bfa"][rx="1.5"]') };
for (const [name, rect] of Object.entries(minis)) Object.assign(cards[name], { mini: rect, mx: +rect.getAttribute("x"), my: +rect.getAttribute("y") });

// Where a link leaves a card: on the side that faces the other one, away from the round corners.
function leave(card, other) {
  const cx = card.x + card.w / 2, cy = card.y + card.h / 2;
  const dx = other.x + other.w / 2 - cx, dy = other.y + other.h / 2 - cy;
  const flat = Math.abs(dx) * card.h > Math.abs(dy) * card.w;
  const keep = (v, half) => Math.max(26 - half, Math.min(half - 26, v));
  if (flat) return { x: cx + Math.sign(dx) * card.w / 2, y: cy + keep(dy / Math.abs(dx) * card.w / 2, card.h / 2), nx: Math.sign(dx), ny: 0 };
  const s = Math.sign(dy) || 1;
  return { x: cx + keep(dx / (Math.abs(dy) || 1) * card.h / 2, card.w / 2), y: cy + s * card.h / 2, nx: 0, ny: s };
}

function draw() {
  for (const { line, to, plug, label, tint } of links) {
    const a = leave(cards.originels, to), b = leave(to, cards.originels);
    const pull = Math.max(28, Math.hypot(a.x - b.x, a.y - b.y) * 0.45);
    const c1 = [a.x + a.nx * pull, a.y + a.ny * pull], c2 = [b.x + b.nx * pull, b.y + b.ny * pull];
    line.setAttribute("d", `M${a.x} ${a.y}C${c1} ${c2} ${b.x} ${b.y}`);
    plug.setAttribute("d", `M${b.x - b.ny * 6} ${b.y - b.nx * 6}L${b.x + b.ny * 6} ${b.y + b.nx * 6}`);
    // a gradient without width would not be drawn
    for (const [k, v] of Object.entries({ x1: a.x, y1: a.y, x2: b.x + 0.1, y2: b.y + 0.1 })) tint.setAttribute(k, v);
    label?.setAttribute("x", (a.x + 3 * c1[0] + 3 * c2[0] + b.x) / 8);
    label?.setAttribute("y", (a.y + 3 * c1[1] + 3 * c2[1] + b.y) / 8 + 4);
  }
}
draw();

for (const card of Object.values(cards)) {
  let from;
  card.node.addEventListener("pointerdown", event => {
    if (event.pointerType === "touch" || event.button) return;
    event.preventDefault();
    panel(null);
    from = { px: event.clientX, py: event.clientY, x: card.x, y: card.y };
    card.node.setPointerCapture(event.pointerId);
    card.node.classList.add("held");
  });
  card.node.addEventListener("pointermove", event => {
    if (!from) return;
    const scale = 1180 / board.clientWidth;
    card.x = Math.max(72, Math.min(1172 - card.w, from.x + (event.clientX - from.px) * scale));
    card.y = Math.max(64, Math.min(752 - card.h, from.y + (event.clientY - from.py) * scale));
    card.node.setAttribute("transform", `translate(${card.x - card.x0} ${card.y - card.y0})`);
    card.mini?.setAttribute("x", card.mx + (card.x - card.x0) * 0.147);
    card.mini?.setAttribute("y", card.my + (card.y - card.y0) * 0.147);
    draw();
  });
  card.node.addEventListener("lostpointercapture", () => { from = null; card.node.classList.remove("held"); });
}

// Inside a .hush file: how far down its section we are picks the step.
const tour = document.getElementById("inside");
const parts = [...tour.querySelectorAll("[data-k]")];
const steps = [...tour.querySelectorAll(".steps li")];
let waiting = false;

function follow() {
  waiting = false;
  const moving = !calm.matches && wide.matches;
  tour.classList.toggle("scrolls", moving);
  let step = 4;
  if (moving) {
    const box = tour.getBoundingClientRect();
    const run = box.height - innerHeight;
    step = Math.max(0, Math.min(4, Math.floor((run > 0 ? -box.top / run : 1) * 5.4)));
  }
  parts.forEach(part => { part.dataset.on = Number(part.dataset.k) <= step ? "on" : "off"; });
  steps.forEach((item, i) => { item.dataset.state = i === step ? "now" : i < step ? "done" : "next"; });
}
const ask = () => { if (!waiting) { waiting = true; requestAnimationFrame(follow); } };
addEventListener("scroll", ask, { passive: true });
addEventListener("resize", ask);
calm.addEventListener("change", ask);
follow();

// The commands type themselves once the terminal is in sight.
const term = document.getElementById("term");
new IntersectionObserver(([seen], watch) => {
  if (!seen.isIntersecting) return;
  watch.disconnect();
  if (!calm.matches) term.classList.add("run");
}, { threshold: 0.4 }).observe(term);

// The language menu closes when you click elsewhere.
document.addEventListener("pointerdown", event => {
  const menu = document.querySelector(".lang");
  if (menu && !menu.contains(event.target)) menu.open = false;
});

// Copies the install command.
const copy = document.getElementById("copy");
copy.addEventListener("click", async () => {
  try { await navigator.clipboard.writeText(document.getElementById("command").textContent); } catch { return; }
  const label = copy.textContent;
  if (label === copy.dataset.done) return;
  copy.textContent = copy.dataset.done;
  setTimeout(() => { copy.textContent = label; }, 1500);
});

// Real numbers, read from GitHub: downloads, stars, version. If GitHub doesn't answer, they stay hidden.
(async () => {
  const KEY = "hush-stats";
  let stats = null;
  try { stats = JSON.parse(sessionStorage.getItem(KEY)); } catch {}
  if (!stats || Date.now() - stats.at > 600000) {
    const read = async path => {
      const answer = await fetch("https://api.github.com/repos/originels/hush" + path);
      if (!answer.ok) throw new Error(answer.status);
      return answer.json();
    };
    const [repo, releases] = await Promise.all([read(""), read("/releases?per_page=100")]);
    const files = releases.flatMap(release => release.assets).filter(file => /\.(dmg|zip)$/.test(file.name));
    stats = {
      at: Date.now(),
      stars: repo.stargazers_count,
      downloads: files.reduce((sum, file) => sum + file.download_count, 0),
      version: releases.find(release => !release.prerelease && !release.draft)?.tag_name || "",
    };
    try { sessionStorage.setItem(KEY, JSON.stringify(stats)); } catch {}
  }
  const lang = document.documentElement.lang;
  for (const name of ["downloads", "stars"]) {
    const item = document.getElementById(name);
    const word = new Intl.PluralRules(lang).select(stats[name]) === "one" ? item.dataset.one : item.dataset.many;
    item.textContent = stats[name].toLocaleString(lang) + " " + word;
    item.parentElement.hidden = false;
  }
  const line = document.getElementById("version");
  if (stats.version) { line.textContent = stats.version; line.hidden = false; }
})().catch(() => {});
