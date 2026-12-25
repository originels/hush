// The cards of a project on the globe, which opens into a map as one comes closer (PlacesPage.swift, on the Mac). It is
// made of the places in their details, and keeps nothing of its own. The land and the names come with the app; only the
// streets, if one wants them, are asked of GitHub (streets.js).

const { aroundPlaces, drawPlaces, globe } = (() => {
const RAD = Math.PI / 180, within = (low, high, x) => Math.max(low, Math.min(high, x));
/** The places as last read, the cards shown, the places chosen (their keys), and whether the list of the misread is open. */
let located = { inv: null, list: null }, placesOf = "all", chosen = [], asking_ = false, offering = false;
/** The centre, and how close: 1 shows the whole globe. */
let spin = [8, 28], near_ = 1, land = null, sights = { key: "", list: [] }, spots_ = [];
const plane = el("canvas"), pen = plane.getContext("2d"), layer = el("div", "layer"), reach = el("div", "reach");
$("places").append(plane, layer, reach);

// ── The land ──
const mercator = lat => Math.log(Math.tan(Math.PI / 4 + within(-84.5, 84.5, lat) * RAD / 2)) / RAD;
/** What a ring needs to be drawn fast: on the sphere, and on the map. `drawn`: the lines the other rings have. */
function prepared(kept, drawn) {
  const n = kept.length, r = { n, lon: new Float32Array(n), my: new Float32Array(n), x: new Float32Array(n), y: new Float32Array(n), z: new Float32Array(n), seam: new Uint8Array(n), west: 180, east: -180 };
  const middle = [0, 0, 0];
  kept.forEach(([lon, lat], i) => {
    const c = Math.cos(lat * RAD);
    r.lon[i] = lon; r.my[i] = mercator(lat);
    middle[0] += r.x[i] = c * Math.cos(lon * RAD); middle[1] += r.y[i] = c * Math.sin(lon * RAD); middle[2] += r.z[i] = Math.sin(lat * RAD);
    // not drawn: the edges of the sheet the world was cut on, and a border its other country draws
    const line = drawn && i ? [kept[i - 1], kept[i]].map(String).sort().join(" ") : "";
    r.seam[i] = i && (drawn?.has(line) || Math.abs(lon) > 179.98 && Math.abs(kept[i - 1][0]) > 179.98 || lat < -89 || kept[i - 1][1] < -89) ? 1 : 0;
    if (line) drawn.add(line);
    r.west = Math.min(r.west, lon); r.east = Math.max(r.east, lon);
  });
  const long = Math.hypot(...middle) || 1;
  r.at = middle.map(v => v / long);
  r.around = 0;
  for (let i = 0; i < n; i++) r.around = Math.max(r.around, Math.acos(within(-1, 1, r.x[i] * r.at[0] + r.y[i] * r.at[1] + r.z[i] * r.at[2])));
  return r;
}
async function readLand() {
  if (land) return;
  const a = await invoke("atlas", { lang });
  const rings = a.rings.map(steps => { let x = 0, y = 0; const all = []; for (let i = 0; i < steps.length; i += 2) all.push([(x += steps[i]) / 100, (y += steps[i + 1]) / 100]); return all; });
  // from far, small steps would not be seen
  const levels = [0.4, 0.2, 0.1, 0].map(step => {
    // in each square, all the lines keep the same point: two countries still share their border
    const kept = new Map(), drawn = new Set(), square = ([x, y]) => Math.floor(x / step) * 4000 + Math.floor(y / step), before = (a, b) => a[0] - b[0] || a[1] - b[1];
    if (step) for (const r of rings) for (const p of r) { const k = square(p), old = kept.get(k); if (!old || before(p, old) < 0) kept.set(k, p); }
    return rings.map(r => prepared(step ? r.filter((p, n) => !n || n === r.length - 1 || !before(kept.get(square(p)), p)) : r, drawn)).filter(r => r.n > 3 && (!step || Math.max(r.east - r.west, r.around / RAD) > step));
  });
  land = { levels, dots: prepared(Array.from({ length: a.dots.length / 2 }, (_, i) => [a.dots[2 * i] / 100, a.dots[2 * i + 1] / 100])), countries: a.countries };
}

// ── The view ──
/** `t` is 0 on the globe and 1 on the map; between the two, each point slides from one to the other. */
function view() {
  const w = plane.clientWidth, h = plane.clientHeight, top = 82, x = w / 2, y = (top + h) / 2, base_ = Math.max(60, Math.min(w * 0.44, (h - top) / 2 - 22));
  // the map only begins once the edge of the globe is out of sight
  const start = Math.max(2.4, 1.12 * Math.hypot(x, y) / base_), end = start * 1.9, squeeze = Math.cos(spin[1] * RAD), north = mercator(spin[1]), most = Math.max(end * 2, streets.most(spin[0], north, squeeze) / RAD / base_);
  const r = base_ * near_, u = within(0, 1, Math.log(near_ / start) / Math.log(end / start));
  return { w, h, x, y, r, start, end, most, t: u * u * (3 - 2 * u), degree: r * RAD, lon: spin[0], north, squeeze };
}
/** Turns points into places on the screen. Behind the horizon, a point goes away from the centre, never back to it. */
function eye(v) {
  const [a, b, c, d] = [Math.sin(spin[0] * RAD), Math.cos(spin[0] * RAD), Math.sin(spin[1] * RAD), Math.cos(spin[1] * RAD)], s = v.degree * d, m = mercator(spin[1]), out = [0, 0, 0];
  return {
    /** How far in front, from 1 at the centre to 0 at the horizon. */
    front: (x, y, z) => c * z + d * (b * x + a * y),
    at(x, y, z, east, my) {
      const q = b * x + a * y;
      let px = b * y - a * x, py = d * z - c * q;
      const front = c * z + d * q;
      if (v.t > 0 && front < 0) { const k = (1 - front) / Math.max(0.02, Math.hypot(px, py)); px *= k; py *= k; }
      px = v.x + px * v.r; py = v.y - py * v.r;
      if (v.t > 0) { px += (v.x + east * s - px) * v.t; py += (v.y - (my - m) * s - py) * v.t; }
      out[0] = px; out[1] = py; out[2] = front;
      return out;
    },
  };
}
const eastOf = lon => ((lon - spin[0] + 540) % 360 + 360) % 360 - 180;
function pointAt(e, lon, lat) {
  const c = Math.cos(lat * RAD);
  return [...e.at(c * Math.cos(lon * RAD), c * Math.sin(lon * RAD), Math.sin(lat * RAD), eastOf(lon), mercator(lat))];
}
function outlines(v, e) {
  const shape = new Path2D(), coast = new Path2D(), level = land.levels[v.degree < 9 ? 0 : v.degree < 22 ? 1 : v.degree < 40 ? 2 : 3], far = (v.t > 0 && Math.abs(spin[1]) < 60 ? 76 : 90) * RAD, half = v.t === 1 ? v.w / 2 / (v.degree * Math.cos(spin[1] * RAD)) : 180;
  // the edge of the globe is out of sight once the map begins
  for (const r of level) {
    if (v.t < 1 && Math.acos(within(-1, 1, e.front(...r.at))) - r.around > far) continue;
    if (v.t === 0) {
      let on = false;
      for (let i = 0; i < r.n; i++) {
        const p = e.at(r.x[i], r.y[i], r.z[i], 0, 0);
        if (p[2] <= 0) { on = false; continue; }
        if (on && !r.seam[i]) coast.lineTo(p[0], p[1]); else coast.moveTo(p[0], p[1]);
        on = true;
      }
      continue;
    }
    for (const turn_ of [-360, 0, 360]) {
      const off = turn_ - spin[0];
      if (r.east + off < -half || r.west + off > half) continue;
      for (let i = 0, out = 0; i < r.n; i++) {
        const east = r.lon[i] + off, p = e.at(r.x[i], r.y[i], r.z[i], within(-180, 180, east), r.my[i]);
        if (i) shape.lineTo(p[0], p[1]); else shape.moveTo(p[0], p[1]);
        // two points out of the same side of the window: nothing to draw between them
        const side_ = (p[0] < 0 ? 1 : p[0] > v.w ? 2 : 0) | (p[1] < 0 ? 4 : p[1] > v.h ? 8 : 0), away = side_ & out;
        out = side_;
        if (i && !r.seam[i] && !away && Math.abs(east) < 180) coast.lineTo(p[0], p[1]); else coast.moveTo(p[0], p[1]);
      }
      shape.closePath();
    }
  }
  return [shape, coast];
}

// ── The places ──
const placeKey = s => s.precision === "country" ? s.country : `${s.lat.toFixed(3)},${s.lon.toFixed(3)}`;
// a point without a city goes by its card
const placeName = (s, i) => s.city ?? (s.precision === "exact" ? i.title : s.country_name ?? s.value);
/** The places of the cards shown, each with its cards. */
function gathered() {
  const takes = DATED.find(([k]) => k === placesOf)[2], all = new Map(), unread = [];
  for (const s of located.inv === current && located.list || []) {
    const i = byId(s.item);
    if (!i || !takes(i)) continue;
    if (!s.precision) { unread.push([s, i]); continue; }
    const k = placeKey(s);
    if (!all.has(k)) all.set(k, { key: k, name: placeName(s, i), country: s.country_name, code: s.country, only: s.precision === "country", lat: s.lat, lon: s.lon, cards: [] });
    all.get(k).cards.push([s, i]);
  }
  return { places: [...all.values()], unread };
}
function paint() {
  if (page !== "places" || !land) return;
  const k = devicePixelRatio || 1, v = view(), g = pen, e = eye(v);
  if (!v.w || !v.h) return;
  if (plane.width !== Math.round(v.w * k) || plane.height !== Math.round(v.h * k)) { plane.width = Math.round(v.w * k); plane.height = Math.round(v.h * k); }
  g.setTransform(k, 0, 0, k, 0, 0);
  g.clearRect(0, 0, v.w, v.h);
  const [shape, coast] = outlines(v, e), seen = (x, y) => x > -20 && x < v.w + 20 && y > -20 && y < v.h + 20;
  if (v.t > 0) { g.fillStyle = `rgba(20, 21, 25, ${v.t * v.t})`; g.fill(shape); }
  g.strokeStyle = `rgba(255, 255, 255, ${0.2 + 0.08 * v.t})`;
  g.lineWidth = 0.8;
  g.lineJoin = "round";
  g.stroke(coast);
  const under_ = v.t === 1 ? streets.draw(g, v, k) : null;
  if (v.t < 1) {
    const d = land.dots, size_ = Math.min(1.5, Math.sqrt(near_)) * 1.6;
    g.fillStyle = "#fff";
    for (let i = 0; i < d.n; i++) {
      const p = e.at(d.x[i], d.y[i], d.z[i], eastOf(d.lon[i]), d.my[i]);
      if (p[2] < 0.03 || !seen(p[0], p[1])) continue;
      g.globalAlpha = (0.1 + 0.24 * p[2]) * (1 - v.t);
      g.fillRect(p[0] - size_ / 2, p[1] - size_ / 2, size_, size_);
    }
    g.globalAlpha = 1;
  }
  if (v.t === 0) { g.beginPath(); g.arc(v.x, v.y, v.r, 0, 7); g.strokeStyle = "rgba(255, 255, 255, 0.5)"; g.lineWidth = 1; g.stroke(); }

  // two places too close to be told apart are one, until one comes closer
  const { places } = gathered();
  spots_ = [];
  for (const p of places.sort((a, b) => b.cards.length - a.cards.length)) {
    const [x, y, front] = pointAt(e, p.lon, p.lat);
    if (v.t < 1 && front <= 0.02 || !seen(x, y)) continue;
    const by = !p.only && spots_.find(s => !s.only && Math.hypot(s.x - x, s.y - y) < 20);
    if (by) { by.count += p.cards.length; by.places.push(p); } else spots_.push({ x, y, count: p.cards.length, places: [p], only: p.only });
  }
  const isOn = s => s.places.some(p => chosen.includes(p.key));
  g.textAlign = "center";
  g.textBaseline = "middle";
  const letters = getComputedStyle(document.body).fontFamily, round = s => s.count > 1 ? 11 : s.only ? 8 : 5;
  for (const s of spots_) {
    const colour = isOn(s) ? "#4c9bff" : "#f5f6f8", r = round(s);
    g.beginPath(); g.arc(s.x, s.y, r + 3, 0, 7); g.fillStyle = "#000"; g.fill();
    g.beginPath(); g.arc(s.x, s.y, r, 0, 7);
    // a country without a city: the point is not where the card is
    if (s.only) { g.setLineDash([3, 3]); g.strokeStyle = colour; g.lineWidth = 1.6; g.stroke(); g.setLineDash([]); } else { g.fillStyle = colour; g.fill(); }
    if (s.count > 1) { g.fillStyle = s.only ? colour : "#000"; g.font = `600 11px ${letters}`; g.fillText(s.count.toLocaleString(lang), s.x, s.y + 0.5); }
  }
  // a name is written only where nothing is under it
  // by squares of the screen: each name only looks around itself
  const taken = new Map(), squares = (a, b, c, d) => { const all = []; for (let x = Math.floor(a / 48); x <= c / 48; x++) for (let y = Math.floor(b / 48); y <= d / 48; y++) all.push(x * 4096 + y); return all; };
  const take = b => { for (const s of squares(...b)) if (taken.has(s)) taken.get(s).push(b); else taken.set(s, [b]); };
  for (const s of spots_) { const r = round(s) + 1; take([s.x - r, s.y - r, s.x + r, s.y + r]); }
  const free_ = (x, y, w) => !squares(x, y - 7, x + w, y + 7).some(s => taken.get(s)?.some(b => x < b[2] && x + w > b[0] && y - 7 < b[3] && y + 7 > b[1]));
  const write = (text, x, y, w, colour) => { take([x - 4, y - 9, x + w + 4, y + 9]); g.lineWidth = 4; g.strokeStyle = "#000"; g.strokeText(text, x, y); g.fillStyle = colour; g.fillText(text, x, y); };
  g.textAlign = "left";
  g.direction = "ltr";
  g.font = `500 11.5px ${letters}`;
  for (const s of [...spots_].sort((a, b) => isOn(b) - isOn(a) || b.count - a.count)) {
    const r = round(s) + 7, text = shortened(s.places[0].name) + (s.places.length > 1 ? ` +${(s.places.length - 1).toLocaleString(lang)}` : ""), w = g.measureText(text).width;
    const at = [[s.x + r, s.y], [s.x - w - r, s.y], [s.x - w / 2, s.y + r + 6], [s.x - w / 2, s.y - r - 6]].find(([x, y]) => free_(x, y, w));
    if (at) write(text, ...at, w, isOn(s) ? "#f5f6f8" : "#c9ccd2");
  }
  if (v.t > 0.4) {
    g.globalAlpha = (v.t - 0.4) / 0.6;
    const cities = list => {
      if (v.degree <= 28) return;
      g.font = `11px ${letters}`;
      for (const c of list) {
        const [x, y] = pointAt(e, c.lon, c.lat), w = g.measureText(c.name).width;
        if (!seen(x, y) || !free_(x - 3, y, w + 12)) continue;
        g.fillStyle = "#8e939c";
        g.fillRect(x - 1.5, y - 1.5, 3, 3);
        write(c.name, x + 7, y, w, "#a5a9b1");
      }
    };
    // the largest cities, then the countries, then the others where there is room
    cities(sights.list.slice(0, 12));
    if (under_) streets.names(g, v, under_, letters, { free: free_, write, take, known: new Set([...sights.list, ...places].map(c => c.name.toLowerCase())) });
    const bare = new Set(places.filter(p => p.only).map(p => p.code));
    if (v.degree < 160) {
      g.font = `500 11px ${letters}`;
      for (const c of land.countries) {
        if (bare.has(c.code)) continue;
        const [x, y, front] = pointAt(e, c.lon, c.lat), w = g.measureText(c.name).width;
        if (front > 0 && seen(x, y) && c.wide * v.degree * Math.cos(spin[1] * RAD) > w * 1.1 && free_(x - w / 2, y, w)) write(c.name, x - w / 2, y, w, "#8e939c");
      }
    }
    cities(sights.list.slice(12));
    g.globalAlpha = 1;
  }
  $("whole").hidden = near_ < 1.05 && near_ > 0.95;
  $("credit").hidden = !under_;
  if (offering !== streets.offered(v)) { offering = !offering; drawAround(); }
  look(v);
}
const shortened = text => text.length > 34 ? text.slice(0, 33) + "…" : text;
/** The cities in sight, asked once the view rests. */
let looking = 0, resting = 0;
function look(v) {
  clearTimeout(resting);
  resting = setTimeout(() => {
    if (page !== "places") return;
    const v = view();
    // back to the cities, rather than nothing at all
    if (near_ > v.most * 1.01 && streets.lost(v)) return fly(...spin, v.most);
    streets.look(v);
  }, 90);
  if (v.t < 0.4 || v.degree < 28) return;
  const high = v.h / 2 / v.degree * 1.4, wide = Math.min(179, v.w / 2 / (v.degree * Math.cos(spin[1] * RAD)) * 1.4), turned = x => ((x + 540) % 360 + 360) % 360 - 180;
  const box = { lat: [spin[1] - high, spin[1] + high], lon: [turned(spin[0] - wide), turned(spin[0] + wide)] }, key = JSON.stringify(box);
  if (key === sights.key) return;
  sights.key = key;
  clearTimeout(looking);
  looking = setTimeout(async () => {
    const list = await invoke("cities_in", { lang, ...box, most: 140 }).catch(() => null);
    if (list && sights.key === key) { sights.list = list; soon(); }
  }, 90);
}
let due = 0;
function soon() { due ||= requestAnimationFrame(() => { due = 0; paint(); }); }

// ── Moving ──
/** How close one may come there. */
function mostAt(lon, lat) { const was = spin; spin = [lon, within(-78, 78, lat)]; const { most } = view(); spin = was; return most; }
let trip = 0;
function fly(lon, lat, near) {
  cancelAnimationFrame(trip);
  const v = view(), to = within(0.7, Math.max(near_, mostAt(lon, lat)), near), from_ = [...spin, near_], east = eastOf(lon), t0 = performance.now(), long = matchMedia("(prefers-reduced-motion: reduce)").matches ? 1 : 650;
  const step = now => {
    const t = within(0, 1, (now - t0) / long), k = t * t * (3 - 2 * t);
    near_ = from_[2] * (to / from_[2]) ** k;
    spin = [from_[0] + east * k, from_[1] + (within(-78, 78, lat) - from_[1]) * k];
    paint();
    if (t < 1) trip = requestAnimationFrame(step); else spin[0] = ((spin[0] + 540) % 360 + 360) % 360 - 180;
  };
  trip = requestAnimationFrame(step);
}
function slide(x, y) {
  const v = view(), k = 1 / v.degree;
  spin = [((spin[0] - x * k / (1 - v.t + v.t * Math.cos(spin[1] * RAD)) + 540) % 360 + 360) % 360 - 180, within(-78, 78, spin[1] + y * k)];
}
/** Comes closer to this point of the screen: more and more as the map opens, as the globe turns about its middle. */
function closer_(factor, x, y) {
  cancelAnimationFrame(trip);
  const v = view(), was = near_;
  // where there are no streets, one goes no closer, but is not sent back
  near_ = within(0.7, Math.max(near_, v.most), near_ * factor);
  const f = near_ / was, k = f > 1 ? within(0, 1, near_ / v.start) : v.t;
  slide(-(x - v.x) * (f - 1) * k, -(y - v.y) * (f - 1) * k);
  soon();
}
const under = e => { const b = plane.getBoundingClientRect(), x = e.clientX - b.left, y = e.clientY - b.top; return { x, y, spot: spots_.find(s => Math.hypot(s.x - x, s.y - y) < 16) }; };
let held = null;
plane.onpointerdown = e => {
  if (e.button) return;
  held = { x: e.clientX, y: e.clientY, moved: false };
  cancelAnimationFrame(trip);
  plane.setPointerCapture(e.pointerId);
  plane.focus({ focusVisible: false });
};
plane.onpointermove = e => {
  if (!held) { plane.classList.toggle("on", !!under(e).spot); return; }
  const x = e.clientX - held.x, y = e.clientY - held.y;
  if (!held.moved && Math.hypot(x, y) < 3) return;
  held = { x: e.clientX, y: e.clientY, moved: true };
  plane.classList.add("drag");
  slide(x, y);
  soon();
};
plane.onpointerup = plane.onpointercancel = e => {
  const click = held && !held.moved && e.type === "pointerup";
  held = null;
  plane.classList.remove("drag");
  if (!click) return;
  const { spot } = under(e);
  if (spot) openSpot(spot); else if (chosen.length) { chosen = []; drawAround(); soon(); }
};
/** Several places in one: closer, until they come apart. */
function openSpot(s) {
  const v = view();
  if (s.places.length > 1 && near_ < v.most * 0.95) return fly(s.places[0].lon, s.places[0].lat, Math.max(v.end, near_ * 2.2));
  chosen = s.places.map(p => p.key);
  drawAround();
  soon();
}
plane.addEventListener("wheel", e => {
  e.preventDefault();
  const { x, y } = under(e), lines = e.deltaMode === 1 ? 30 : e.deltaMode === 2 ? 400 : 1;
  closer_(Math.exp(-within(-240, 240, e.deltaY * lines) * (e.ctrlKey ? 0.012 : 0.0025)), x, y);
}, { passive: false });
plane.ondblclick = e => { if (under(e).spot) return; const { x, y } = under(e), v = view(), was = [...spin]; slide(v.x - x, v.y - y); const to = spin; spin = was; fly(...to, near_ * 2.5); };
plane.tabIndex = 0;
plane.onkeydown = e => {
  const arrow = { ArrowLeft: [60, 0], ArrowRight: [-60, 0], ArrowUp: [0, 60], ArrowDown: [0, -60] }[e.key], v = view();
  if (e.ctrlKey || e.metaKey || e.altKey) return;
  if (arrow) { slide(...arrow); soon(); } else if (e.key === "+" || e.key === "=") closer_(1.4, v.x, v.y); else if (e.key === "-") closer_(1 / 1.4, v.x, v.y);
  else if (e.key === "0") toGlobe(); else if (e.key === "Escape" && (chosen.length || asking_)) { chosen = []; asking_ = false; drawAround(); soon(); } else return;
  e.preventDefault();
  e.stopPropagation();
};
const toGlobe = () => fly(spin[0], within(-45, 45, spin[1]), 1);

// ── What is around ──
async function readPlaces() {
  const inv = current, first = located.inv !== inv;
  const [list] = await Promise.all([invoke("places", { inv, lang }), readLand()]).catch(e => { toast(wrong(e)); return [[]]; });
  if (current !== inv) return;
  located = { inv, list };
  if (first) {
    // the side of the world where most of them are
    const sum = [0, 0, 0];
    for (const s of list) if (s.precision) { const c = Math.cos(s.lat * RAD); sum[0] += c * Math.cos(s.lon * RAD); sum[1] += c * Math.sin(s.lon * RAD); sum[2] += Math.sin(s.lat * RAD); }
    spin = Math.hypot(...sum) > 0.1 ? [Math.atan2(sum[1], sum[0]) / RAD, within(-40, 40, Math.atan2(sum[2], Math.hypot(sum[0], sum[1])) / RAD)] : [8, 28];
    near_ = 1; chosen = []; asking_ = false; placesOf = "all";
  }
  drawAround();
  paint();
}
streets.changed = soon;
function drawPlaces() { if (page === "places") readPlaces(); else streets.forget(); }
/** Writes one of the cities a name could be in its stead, in the detail it was read in. */
function settle(s, i, label) {
  const all = (i.fields ?? []).map(f => ({ name: f.name, value: f.value })), n = all.findIndex(f => f.name === s.field && f.value.trim() === s.value);
  if (n >= 0) all[n].value = label; else if (!s.field) all.push({ name: "Ville", value: label }); else return openDated(i);
  change([{ op: "update", item: i.uuid, patch: { fields: all, ...i.url_at != null ? { url_at: i.url_at } : {} } }]);
}
function drawAround() {
  if (page !== "places") return;
  const focus = layer.contains(document.activeElement) ? [...layer.querySelectorAll("button")].indexOf(document.activeElement) : -1;
  const { places, unread } = gathered(), ready = located.inv === current && located.list, lands_ = new Set(places.map(p => p.code).filter(Boolean)).size;
  chosen = chosen.filter(k => places.some(p => p.key === k));
  if (!unread.length) asking_ = false;
  const about = !places.length ? called : [tr("%lld lieux", places.length), lands_ && tr("%lld pays", lands_)].filter(Boolean).join(" · ");
  const pills = el("div", "pills", ...DATED.map(([k, text]) => {
    const b = action(text, k === placesOf ? "pill on" : "pill", () => { placesOf = k; drawAround(); soon(); });
    b.setAttribute("aria-pressed", k === placesOf);
    return b;
  }));
  const add = push("plus", tr("Ajouter un lieu"), "main", () => pickItem(tr("Choisis la carte à placer"), tr("Rien encore"), items, i => editCard(i, i.kind, null, null, "Ville")));
  add.title = tr("Choisis une carte, puis écris sa ville");
  const label = (s, i) => s.field && fieldName(s.field, i.fields ?? []);
  const mine = places.filter(p => chosen.includes(p.key)), cards = mine.flatMap(p => p.cards);
  let card = "";
  if (mine.length) {
    const name = el("strong", "", mine.map(p => p.name).join(", ")), only = mine.every(p => p.only);
    name.dir = "auto";
    card = el("aside", "float sheet_", el("header", "", el("div", "words", name, el("small", "", only ? tr("Le pays est connu, pas la ville") : [...new Set(mine.map(p => p.country).filter(c => c && c !== mine[0].name))].join(", "))), closer(() => { chosen = []; drawAround(); soon(); plane.focus(); })),
      el("div", "all", ...cards.map(([s, i]) => {
        const title = el("strong", "", i.title), b = el("button", "row", el("span", "square", icon(symbol(i), 13)), el("span", "words", title, el("small", "", [typeName(i), label(s, i)].filter(Boolean).join(" · "))));
        title.dir = "auto";
        b.style.setProperty("--tint", tint(i));
        b.onclick = () => openDated(i);
        return el("div", "", b, tool("network", tr("Voir sur le graphe"), () => showSame({ project: current, item: i.uuid })));
      })));
  }
  const ask = !unread.length ? "" : action("", "pill ask", () => { asking_ = !asking_; drawAround(); });
  if (ask) { ask.append(el("i"), tr("%lld lieux à préciser", unread.length)); ask.setAttribute("aria-expanded", asking_); }
  const misread = !asking_ ? "" : el("section", "float sheet_ misplaced", ...unread.map(([s, i]) => {
    const value = el("strong", "", s.value), many = s.choices?.length;
    value.dir = "auto";
    const b = !writable ? "" : action(many ? tr("Choisir") : tr("Corriger"), "", () => {
      if (!many) return openDated(i);
      const r = b.getBoundingClientRect();
      menu(r.left, r.bottom + 4, [s.choices.map(c => ["mappin", c.label, () => settle(s, i, c.label)])], [tr("plusieurs villes ont ce nom"), s.value]);
    });
    return el("div", "", el("span", "words", value, el("small", "", [i.title, label(s, i), many ? tr("plusieurs villes ont ce nom") : tr("pas compris")].filter(Boolean).join(" · "))), b);
  }));
  const none = ready && !places.length ? el("div", "float none", el("strong", "", placesOf === "all" ? tr("Aucun lieu") : tr("Rien trouvé")), placesOf === "all" ? el("p", "soft", tr("Écris une ville, un pays ou des coordonnées dans les détails d'une carte : elle se place ici toute seule.")) : "") : "";
  const whole = tool("globe", tr("Revenir au globe"), toGlobe, 15), step_ = f => () => { const v = view(); fly(...spin, near_ * f); };
  whole.id = "whole";
  const credit = el("small", "credit", "© OpenStreetMap");
  credit.id = "credit";
  credit.hidden = true;
  const offer = !offering ? "" : el("div", "float none offer", el("strong", "", tr("Afficher les rues ?")), el("p", "soft", tr("Elles viennent du GitHub de Hush, par petits morceaux quand tu zoomes, et rien n'est gardé sur ton ordinateur. GitHub voit ton adresse IP et peut deviner la zone que tu regardes.")),
    el("div", "row_", action(tr("Non merci"), "", () => streets.choose(false)), action(tr("Afficher les rues"), "main", () => streets.choose(true))));
  whole.hidden = near_ < 1.05;
  layer.replaceChildren(hero(tr("Lieux"), about, pills, writable ? add : ""), card, el("div", "low", misread, ask), none, offer, credit,
    el("div", "float bar nearer", whole, tool("minus", tr("Réduire"), step_(1 / 1.8), 15), tool("plus", tr("Agrandir"), step_(1.8), 15)));
  // for the keyboard and for those who do not see the globe: the same places, one after the other
  reach.replaceChildren(...places.map(p => {
    const b = el("button", "", `${p.name}, ${tr("%lld éléments", p.cards.length)}`);
    b.onfocus = () => { if (b.matches(":focus-visible")) fly(p.lon, p.lat, near_); };
    b.onclick = () => { chosen = [p.key]; drawAround(); soon(); };
    return b;
  }));
  plane.setAttribute("role", "img");
  plane.setAttribute("aria-label", `${tr("Lieux")} : ${about}`);
  if (focus >= 0) layer.querySelectorAll("button")[focus]?.focus({ preventScroll: true });
}
new ResizeObserver(() => soon()).observe(plane);
return { aroundPlaces: drawAround, drawPlaces, globe: plane };
})();
