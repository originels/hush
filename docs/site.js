// The Hush site: a small Hush to try, the .hush drawing builds as you scroll, the commands type themselves,
// and the version comes from GitHub. Without this script everything simply shows, finished.
const here = new URL(".", document.currentScript.src).href;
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

// The title: its first words change, letter by letter.
const title = document.querySelector("h1[data-words]");
const words = title.dataset.words.split(",");
const nap = ms => new Promise(done => setTimeout(done, ms));
const sight = (item, change, options) => new IntersectionObserver(list => change(list[list.length - 1].isIntersecting), options).observe(item);

async function type(put, from, to, live) {
  for (let n = from.length; n >= 0; n--) { put(from.slice(0, n)); await nap(38); }
  for (let n = 1; n <= to.length; n++) { await live(); put(to.slice(0, n)); await nap(75); }
}
// Waits while the item is out of sight, so nothing runs for nobody.
function gate(item) {
  let seen = false, wake = [];
  const look = () => { if (seen && !document.hidden) { wake.forEach(go => go()); wake = []; } };
  sight(item, now => { seen = now; look(); });
  document.addEventListener("visibilitychange", look);
  return () => seen && !document.hidden ? Promise.resolve() : new Promise(go => { wake.push(go); });
}

(async () => {
  const text = title.textContent, at = text.indexOf(words[0]), comma = text.indexOf(",");
  if (calm.matches || at < 0 || comma < at) return;
  title.setAttribute("aria-label", text);
  title.innerHTML = '<span class="turn" aria-hidden="true"><span></span><b></b><i></i></span><span class="rest" aria-hidden="true"></span>';
  const [before, word] = title.firstChild.children;
  word.style.fontWeight = "inherit";
  before.textContent = text.slice(0, at);
  word.textContent = words[0];
  title.lastChild.textContent = text.slice(comma + 1).trim();
  const live = gate(title), put = t => { word.textContent = t + (words.includes(t) ? "," : ""); };
  put(words[0]);
  for (let i = 0; ; i = (i + 1) % words.length) {
    await nap(2600);
    await live();
    await type(put, words[i], words[(i + 1) % words.length], live);
  }
})();

// What rises as it comes into view.
if (!calm.matches) {
  const late = new IntersectionObserver(list => list.forEach(({ isIntersecting, target }) => {
    if (isIntersecting) { target.classList.add("seen"); late.unobserve(target); }
  }), { rootMargin: "0px 0px -8% 0px" });
  document.querySelectorAll(".block h2, .byfile > div, .overtor, .linked .card, .flow li, .hub, .wires, .seek p, .orbits, .cli p, .term, .duo > div, .get > *").forEach(item => {
    if (item.closest(".stack")) return;
    item.style.setProperty("--late", Math.min(4, [...item.parentElement.children].indexOf(item)) * 0.07 + "s");
    item.classList.add("rise");
    late.observe(item);
  });
}
document.querySelectorAll(".facts div").forEach((card, i) => card.style.setProperty("--i", i));

// The wires between what goes in, the file and what comes out: measured on the page, so they fit any screen.
const flow = document.querySelector(".flow"), wires = flow.querySelector(".wires"), hub = flow.querySelector(".hub");
function wire() {
  // offsets, not rectangles: what is still rising is measured where it will stand
  const spot = item => {
    let x = 0, y = 0;
    for (let e = item; e !== flow; e = e.offsetParent) { x += e.offsetLeft; y += e.offsetTop; }
    return { x, y, w: item.offsetWidth, h: item.offsetHeight };
  };
  const h = spot(hub), beside = flow.clientWidth > 700;
  const one = (item, out, i) => {
    const c = spot(item);
    let a, b, d;
    if (beside) {
      a = out ? [h.x + h.w, h.y + h.h / 2] : [c.x + c.w, c.y + c.h / 2];
      b = out ? [c.x, c.y + c.h / 2] : [h.x, h.y + h.h / 2];
      const m = (a[0] + b[0]) / 2;
      d = `M${a}C${m} ${a[1]} ${m} ${b[1]} ${b}`;
    } else {
      a = out ? [h.x + h.w / 2, h.y + h.h] : [c.x + c.w / 2, c.y + c.h];
      b = out ? [c.x + c.w / 2, c.y] : [h.x + h.w / 2, h.y];
      const m = (a[1] + b[1]) / 2;
      d = `M${a}C${a[0]} ${m} ${b[0]} ${m} ${b}`;
    }
    return `<path d="${d}"/>` + (calm.matches ? "" : `<circle r="${beside ? 4 : 3}"${out ? ' class="gone"' : ""} style="offset-path: path('${d}'); animation-delay: ${(i * 1.27) % 3.6 - 3.6}s"/>`);
  };
  wires.innerHTML = [...flow.querySelectorAll(".in li")].map((c, i) => one(c, false, i)).join("") + [...flow.querySelectorAll(".out li")].map((c, i) => one(c, true, i + 2)).join("");
}
new ResizeObserver(wire).observe(flow);

// A service's name types itself, and its logo answers.
(async () => {
  if (calm.matches) return;
  const box = document.querySelector(".orbits"), word = box.querySelector(".word"), slot = box.querySelector(".slot");
  const glass = slot.innerHTML, bubbles = [...box.querySelectorAll(".bub")], live = gate(box);
  const put = t => { word.textContent = t; };
  let last = "";
  put("");
  for (let i = 0; ; i = (i + 3) % bubbles.length) {
    const bubble = bubbles[i];
    await live();
    await type(put, last, last = bubble.dataset.name, live);
    bubble.classList.add("hit");
    slot.innerHTML = bubble.innerHTML;
    slot.classList.add("found");
    await nap(1900);
    bubble.classList.remove("hit");
    slot.innerHTML = glass;
    slot.classList.remove("found");
  }
})();

// The globe: half of the Earth at night, turning slowly under the title.
// assets/earth.jpg is made from NASA images (public domain): the distance to the coast above, city lights below.
// assets/relief.jpg holds the mountains. Both go from 90° N down to 33° S.
(() => {
  const earth = document.getElementById("earth"), gl = earth.getContext("webgl2", { alpha: true, antialias: false }), RAD = Math.PI / 180;
  // The map is drawn a little smaller than the ball, so America and Asia both fit on the visible side.
  const ACROSS = 0.68, UP = 0.8, TILT = -13 * RAD, SUNK = 0.3, ROUND = 420000;
  let wide = 0, high = 0, seen = false, running = false, spots = null;

  const SHADER = `#version 300 es
precision highp float;
uniform sampler2D map, relief; uniform vec2 size; uniform vec3 ball; uniform float turn, now, ready;
out vec4 color;
float coast(vec2 at) { return texture(map, vec2(at.x, clamp(at.y, 0.002, 0.498))).r; }
float lights(vec2 at) { return texture(map, vec2(at.x, clamp(at.y, 0.002, 0.498) + 0.5)).r; }
void main() {
  vec2 p = (vec2(gl_FragCoord.x, gl_FragCoord.y) - ball.xy) / ball.z;
  float r = length(p), soft = 1.5 / ball.z;
  // the air around: a thin light against the edge, then nothing
  float out_ = max(r - 1.0, 0.0);
  vec3 air = vec3(0.96, 0.97, 1.0) * (exp(-out_ * 110.0) * 0.5 + exp(-out_ * 16.0) * 0.13);
  vec3 c = air;
  if (r < 1.0) {
    float z = sqrt(1.0 - r * r), ct = cos(${TILT.toFixed(5)}), st = sin(${TILT.toFixed(5)});
    float y = p.y * ct + z * st, d = z * ct - p.y * st;
    float lat = min(asin(clamp(y, -1.0, 1.0)) / ${UP}, 1.5), lon = (atan(p.x, d) + turn) / ${ACROSS};
    vec2 at = vec2(lon / 6.2831853 + 0.5, (0.5 - lat / 3.14159265) * 1024.0 / 1400.0);
    float edge = pow(1.0 - z, 2.0), front = smoothstep(0.02, 0.3, z);
    // how far the coast is, in pixels of this screen: its line stays thin and sharp at any size
    float shore = coast(at) - 0.502, px = max(length(vec2(dFdx(shore), dFdy(shore))), 0.002);
    float ground = smoothstep(-0.7, 0.7, shore / px);
    float line = (1.0 - smoothstep(0.4, 1.6, abs(shore) / px)) * front;
    // the land is dotted, like the board of the app: round dots, evenly spread, each one whole or absent
    float step_ = 3.14159265 / 190.0, up = asin(clamp(y, -1.0, 1.0)), row = (floor(up / step_) + 0.5) * step_;
    float count = max(1.0, floor(380.0 * ${ACROSS} * cos(row))), across = lon / 6.2831853 * count;
    vec2 mid = vec2((floor(across) + 0.5) / count + 0.5, (0.5 - row / ${UP} / 3.14159265) * 1024.0 / 1400.0);
    vec2 away = vec2((fract(across) - 0.5) * 6.2831853 * ${ACROSS} / count * cos(row), up - row) / step_;
    float fine = 1.0 / (step_ * ball.z * max(z, 0.15));
    float dots = 1.0 - smoothstep(0.25 - fine * 0.5, 0.25 + fine * 0.5, length(away));
    dots = mix(dots, 0.2, smoothstep(0.25, 0.6, fine));
    dots *= step(0.502, textureLod(map, vec2(mid.x, clamp(mid.y, 0.002, 0.498)), 0.0).r) * step(0.0, mid.y);
    float hills = textureLod(relief, vec2(mid.x, mid.y * 2.0), 1.0).r;
    float beat = 0.88 + 0.12 * sin(now * 1.3 + floor(at.x * 420.0) * 1.7 + floor(at.y * 300.0) * 2.9);
    float white = ground * 0.03 + dots * (0.16 + hills * 0.5) * (0.35 + 0.65 * front) + line * 0.3 + edge * 0.09;
    white += min(lights(at) * 2.3, 1.0) * beat * front;
    c = vec3(0.96, 0.97, 1.0) * white * ready;
    // the lit rim
    c += vec3(0.96, 0.97, 1.0) * (pow(1.0 - z, 5.0) * 0.16 + smoothstep(0.985, 0.999, r) * 0.55);
    c = mix(c, air, smoothstep(1.0 - soft, 1.0, r));
  }
  // the bottom sinks into the page
  c *= smoothstep(0.0, 0.3, gl_FragCoord.y / size.y) * smoothstep(1.0, 0.86, gl_FragCoord.y / size.y);
  c = min(c, 1.0);
  color = vec4(c, max(max(c.r, c.g), max(c.b, r < 1.0 ? smoothstep(0.0, 0.3, gl_FragCoord.y / size.y) : 0.0)));
}`;

  function prepare() {
    if (!gl) return;
    const program = gl.createProgram();
    for (const [kind, text] of [[gl.VERTEX_SHADER, "#version 300 es\nin vec2 at; void main() { gl_Position = vec4(at, 0, 1); }"], [gl.FRAGMENT_SHADER, SHADER]]) {
      const shader = gl.createShader(kind);
      gl.shaderSource(shader, text);
      gl.compileShader(shader);
      gl.attachShader(program, shader);
    }
    gl.bindAttribLocation(program, 0, "at");
    gl.linkProgram(program);
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) { console.error(gl.getProgramInfoLog(program)); return; }
    gl.useProgram(program);
    gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
    gl.uniform1i(gl.getUniformLocation(program, "relief"), 1);
    spots = Object.fromEntries(["size", "ball", "turn", "now", "ready"].map(name => [name, gl.getUniformLocation(program, name)]));
  }
  let ready = 0, asked = false;
  async function fetchMap() {
    if (asked) return;
    asked = true;
    const pictures = await Promise.all(["earth.jpg?v=2", "relief.jpg?v=1"].map(async name => {
      const picture = new Image();
      picture.src = here + "assets/" + name;
      await picture.decode();
      return picture;
    }));
    const sharp = gl.getExtension("EXT_texture_filter_anisotropic");
    pictures.forEach((picture, i) => {
      gl.activeTexture(gl.TEXTURE0 + i);
      gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.R8, gl.RED, gl.UNSIGNED_BYTE, picture);
      gl.generateMipmap(gl.TEXTURE_2D);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
      gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
      if (sharp) gl.texParameterf(gl.TEXTURE_2D, sharp.TEXTURE_MAX_ANISOTROPY_EXT, 8);
    });
    ready = 1;
    paint(performance.now());
  }

  function paint(now) {
    const R = wide < 700 ? wide * 0.46 : Math.min(wide * 0.4, (high - 84) / (1 - SUNK)), k = earth.width / wide;
    gl.viewport(0, 0, earth.width, earth.height);
    gl.uniform2f(spots.size, earth.width, earth.height);
    gl.uniform3f(spots.ball, wide / 2 * k, -R * SUNK * k, R * k);
    // it starts on Europe, then goes all the way round
    gl.uniform1f(spots.turn, (2 * RAD - (calm.matches ? 0 : now % ROUND / ROUND * Math.PI * 2)) * ACROSS);
    gl.uniform1f(spots.now, calm.matches ? 0 : now / 1000);
    gl.uniform1f(spots.ready, ready);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  }
  function loop(now) {
    if (!seen || calm.matches) { running = false; return; }
    paint(now);
    requestAnimationFrame(loop);
  }
  const start = () => { if (seen && !running && !calm.matches) { running = true; requestAnimationFrame(loop); } };
  prepare();
  if (!spots) { earth.hidden = true; return; }
  new ResizeObserver(() => {
    const sharp = Math.min(2, devicePixelRatio || 1);
    wide = earth.clientWidth; high = earth.clientHeight;
    earth.width = wide * sharp; earth.height = high * sharp;
    paint(performance.now());
  }).observe(earth);
  sight(earth, now => { seen = now; if (now) fetchMap().catch(() => {}); start(); }, { rootMargin: "200px 0px" });
  calm.addEventListener("change", () => { paint(performance.now()); start(); });
})();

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
