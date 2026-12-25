// The streets under the places, from the project's GitHub (Streets.swift, on the Mac; core/crates/hush-streets). Once the
// person said yes, the pieces in sight are asked for as one comes closer, and forgotten when one leaves. Without a
// connection, the map stops at the cities.

const streets = (() => {
const LEVELS = [8, 10, 12, 14], KEPT = 160, AGAIN = 20000;
// kinds, as in piece.rs
const WATER = 0, GREEN = 1, BORDER = 2, RIVER = 3, PATH = 4, RAIL = 5, MINOR = 6, MEDIUM = 7, MAJOR = 8, HIGHWAY = 9, VILLAGE = 10;
/** The colour of a line, how wide it is at zoom 14, and the zoom it is first seen at. */
const LOOK = { [BORDER]: ["#5b5f68", 1.4, 0], [RIVER]: ["#000", 1.6, 10], [PATH]: ["#24262b", 0.9, 14.2], [RAIL]: ["#2c2f36", 1, 11.5], [MINOR]: ["#2a2d33", 1.9, 11.5], [MEDIUM]: ["#363a42", 2.8, 9.5], [MAJOR]: ["#454952", 3.6, 7], [HIGHWAY]: ["#5f646e", 4.6, 7] };
/** `there`: whether this Hush has streets. `zones`: where, once asked. `pieces`: by « zoom/x/y ». */
let calm = "", stretched = false, there = false, zones = null, asking = false, failed = 0, waiting = new Set(), again = 0;
/** The zones whose streets do arrive. */
const opened = new Set();
const pieces = new Map();
invoke("streets", { ask: { op: "ready" } }).then(r => { there = r === true; }, () => {});

/** null: not asked yet. */
const said = () => there ? memory.get("streets") : false;
/** The usual zoom of the maps of the Web, at the centre of a view, in tiles of 512. */
const zoomOf = v => Math.log2(v.degree * v.squeeze * 360 / 512);
const x_ = lon => (lon + 180) / 360, y_ = north => (180 - north) / 360;
const levelOf = zoom => zoom < 7.5 ? 0 : LEVELS[Math.min(3, Math.floor((zoom - 7.5) / 2))];
/** How many points of the screen a degree may take, there: one goes past the cities once the first piece has arrived. */
function most(lon, north, squeeze) {
  const has = said() && opened.has(`${Math.floor(x_(lon) * 256)}/${Math.floor(y_(north) * 256)}`);
  return has ? 2 ** 17 * 512 / 360 / squeeze : 320;
}
/** Whether one is among streets that are no longer there: turned off, or without a connection. */
function lost(v) {
  if (said() && !failed || v.degree <= 321) return false;
  return !LEVELS.some(z => { const s = sight(v, z); return pieces.has(key(z, Math.floor(s.cx), Math.floor(s.cy), s.n)); });
}
function failing() { failed = Date.now(); opened.clear(); clearTimeout(again); again = setTimeout(() => api.changed(), AGAIN + 50); }

/** The tiles in sight at a level: the first and the last, and the size of one on the screen. */
function sight(v, z) {
  const n = 2 ** z, size_ = v.degree * v.squeeze * 360 / n, cx = x_(v.lon) * n, cy = y_(v.north) * n;
  return { n, size: size_, cx, cy, west: Math.floor(cx - v.x / size_), east: Math.floor(cx + (v.w - v.x) / size_), top: Math.max(0, Math.floor(cy - v.y / size_)), low: Math.min(n - 1, Math.floor(cy + (v.h - v.y) / size_)) };
}
const key = (z, x, y, n) => `${z}/${(x % n + n) % n}/${y}`;

const stance = v => `${v.lon} ${v.north} ${v.degree}`;
/** Once the view rests: what was stretched is drawn as it should be, and what is missing is asked for, the nearest to the centre first. */
async function look(v) {
  calm = stance(v);
  if (stretched) api.changed();
  if (!said() || Date.now() - failed < AGAIN || v.degree < 160) return;
  if (!zones) {
    if (asking) return;
    asking = true;
    const list = await invoke("streets", { ask: { op: "zones" } }).catch(() => null);
    asking = false;
    if (!said()) return;
    if (list) zones = new Set(list.map(z => z.join("/"))); else failing();
    return api.changed();
  }
  // a little before the streets, the first piece of the zone at the centre: it says whether one can go on
  const near = levelOf(zoomOf(v)), z = near || LEVELS[0], s = sight(v, z);
  if (!near) { s.west = s.east = Math.floor(s.cx); s.top = s.low = Math.floor(s.cy); }
  const rows = [], by = z - 8;
  for (let y = s.top; y <= s.low; y++) {
    let row = null;
    for (let x = s.west; x <= s.east; x++) {
      const k = key(z, x, y, s.n), at = (x % s.n + s.n) % s.n, missing = !pieces.has(k) && !waiting.has(k) && zones.has(`${at >> by}/${y >> by}`);
      if (!missing) { row = null; continue; }
      if (row && row.east === at - 1) { row.east = at; row.keys.push(k); } else rows.push(row = { z, y, west: at, east: at, keys: [k], far: Math.abs(y + 0.5 - s.cy) });
    }
  }
  rows.sort((a, b) => a.far - b.far);
  for (const { keys, far, ...ask } of rows) {
    if (waiting.size > 40) break;
    keys.forEach(k => waiting.add(k));
    invoke("streets", { ask: { op: "row", ...ask } }).then(list => {
      failed = 0;
      if (!said() || !zones) return;
      keys.forEach((k, n) => pieces.set(k, ready(list[n])));
      for (let x = ask.west; x <= ask.east; x++) opened.add(`${x >> by}/${ask.y >> by}`);
    }, failing).finally(() => { keys.forEach(k => waiting.delete(k)); api.changed(); });
  }
}
/** A piece made ready to be drawn. */
function ready(p) {
  if (!p) return { paths: [], labels: [], places: [], wide: 0 };
  const paths = p.lines.map(([kind, lines]) => {
    const path = new Path2D();
    for (const l of lines) {
      let x = l[0], y = l[1];
      path.moveTo(x, y);
      for (let i = 2; i < l.length; i += 2) path.lineTo(x += l[i], y += l[i + 1]);
      if (kind <= GREEN) path.closePath();
    }
    return [kind, path];
  });
  return { paths, labels: p.labels, places: p.places, wide: 0 };
}

/** Draws one piece, in points of the screen. */
function one(g, p, zoom, k, left, top, wide, high) {
  const by = wide / 4096;
  g.beginPath(); g.rect(left, top, wide, high); g.clip();
  g.fillStyle = "#141519";
  g.fillRect(left, top, wide, high);
  g.setTransform(by, 0, 0, high / 4096, left, top);
  g.lineJoin = "round";
  for (const [kind, path] of p.paths) {
    if (kind <= GREEN) {
      // the shore first: where two waters meet, the one covers the line of the other
      if (kind === WATER) { g.strokeStyle = "#3a3d44"; g.lineWidth = 1.6 * k / by; g.stroke(path); }
      g.fillStyle = kind === WATER ? "#000" : "#191b20";
      g.fill(path);
      continue;
    }
    const [colour, wide_, from_] = LOOK[kind];
    if (zoom < from_) continue;
    g.strokeStyle = colour;
    g.lineWidth = Math.max(0.6, wide_ * 1.55 ** (zoom - 14)) * k / by;
    g.stroke(path);
  }
}

/** Draws them over the land, and gives what can be written on them. `k`: the points of the screen in one of the window. */
function draw(g, v, k) {
  const zoom = zoomOf(v), z = said() && levelOf(zoom), shown = [];
  if (!z || !zones) return null;
  const now = sight(v, z);
  let whole = true;
  for (let y = now.top; y <= now.low; y++) for (let x = now.west; x <= now.east; x++) whole &&= pieces.has(key(z, x, y, now.n));
  const moves = calm !== stance(v), seen = new Set();
  stretched = false;
  // what is not there yet is seen from farther
  for (const l of whole ? [z] : LEVELS.filter(l => l <= z)) {
    const s = l === z ? now : sight(v, l);
    for (let y = s.top; y <= s.low; y++) for (let x = s.west; x <= s.east; x++) {
      const id = key(l, x, y, s.n), p = pieces.get(id);
      if (!p) continue;
      // the last seen are the last forgotten
      pieces.delete(id); pieces.set(id, p);
      const left = Math.round((v.x + (x - s.cx) * s.size) * k), right = Math.round((v.x + (x + 1 - s.cx) * s.size) * k), top = Math.round((v.y + (y - s.cy) * s.size) * k), low = Math.round((v.y + (y + 1 - s.cy) * s.size) * k);
      const wide = right - left, high = low - top, by = wide / 4096;
      seen.add(p);
      g.save();
      g.setTransform(1, 0, 0, 1, 0, 0);
      // moving the map does not draw a piece again: its last picture is moved, or stretched until the view rests
      const grown = p.picture ? wide / p.wide : 0;
      if (Math.abs(wide - p.wide) > 1 && !(moves && grown > 0.6 && grown < 1.7)) {
        p.picture = null;
        // so large that little of it is in sight
        if (wide < 1100 * k) {
          p.picture = Object.assign(document.createElement("canvas"), { width: wide, height: high });
          p.wide = wide;
          one(p.picture.getContext("2d", { alpha: false }), p, zoom, k, 0, 0, wide, high);
        } else p.wide = 0;
      }
      if (p.picture) { stretched ||= Math.abs(wide - p.wide) > 1; g.drawImage(p.picture, left, top, wide, high); } else one(g, p, zoom, k, left, top, wide, high);
      g.restore();
      if (l === z) shown.push([p, left / k, top / k, by / k]);
    }
  }
  for (const p of pieces.values()) if (p.picture && !seen.has(p)) { p.picture = null; p.wide = 0; }
  if (pieces.size > KEPT) for (const id of pieces.keys()) { if (pieces.size <= KEPT) break; pieces.delete(id); }
  return seen.size ? { zoom, shown } : null;
}
/** The names of the districts, then of the streets. `free` and `write`: those of the page. */
function names(g, v, { zoom, shown }, letters, { free, write, take, known }) {
  const seen = (x, y) => x > 0 && x < v.w && y > 0 && y < v.h;
  const places = small => {
    g.font = `500 11px ${letters}`;
    for (const [p, left, top, by] of shown) for (const n of p.places) {
      const x = left + n.x * by, y = top + n.y * by;
      if (n.kind > VILLAGE !== small || !seen(x, y) || known.has(n.name.toLowerCase())) continue;
      const w = g.measureText(n.name).width;
      if (!free(x - w / 2, y, w)) continue;
      known.add(n.name.toLowerCase());
      write(n.name, x - w / 2, y, w, small ? "#7f848d" : "#a5a9b1");
    }
  };
  if (zoom > 9.5) places(false);
  if (zoom > 13) places(true);
  const near = new Map();
  g.font = `10.5px ${letters}`;
  for (const [p, left, top, by] of shown) for (const n of p.labels) {
    // from the longest: what follows is shorter still
    if (n.long * by < 30 || LOOK[n.kind][2] > zoom) continue;
    const x = left + n.x * by, y = top + n.y * by;
    if (!seen(x, y)) continue;
    const w = g.measureText(n.name).width, others = near.get(n.name) ?? [];
    if (n.long * by < w + 8 || others.some(o => Math.hypot(o[0] - x, o[1] - y) < 260)) continue;
    const cos = Math.cos(n.angle), sin = Math.sin(n.angle), steps = Math.ceil(w / 12), on = Array.from({ length: steps + 1 }, (_, i) => (i / steps - 0.5) * w).map(d => [x + d * cos, y + d * sin]);
    if (!on.every(([a, b]) => free(a - 5, b, 10))) continue;
    on.forEach(([a, b]) => take([a - 7, b - 7, a + 7, b + 7]));
    near.set(n.name, [...others, [x, y]]);
    g.save();
    g.translate(x, y); g.rotate(n.angle);
    g.lineWidth = 3; g.strokeStyle = "#141519"; g.strokeText(n.name, -w / 2, 0);
    g.fillStyle = n.kind === RIVER ? "#6b7078" : "#8e939c"; g.fillText(n.name, -w / 2, 0);
    g.restore();
  }
}
/** Nothing of what was looked at stays. */
function forget() {
  clearTimeout(again);
  if (!zones && !pieces.size) return;
  zones = null; failed = 0; opened.clear();
  pieces.clear();
  invoke("streets", { ask: { op: "forget" } }).catch(() => {});
}
function choose(yes) { memory.set("streets", yes); if (!yes) forget(); api.changed(); }
/** `offered`: whether to ask, now that one is close enough to want them. */
const api = { look, lost, draw, names, most, forget, choose, there: () => there, said, offered: v => said() === null && v.degree > 250, changed() {} };
return api;
})();
