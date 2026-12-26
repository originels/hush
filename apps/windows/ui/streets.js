// The streets under the places, from the project's GitHub (Streets.swift, on the Mac; core/crates/hush-streets). Once the
// person said yes, the pieces in sight are asked for as one comes closer, and forgotten when one leaves. Without a
// connection, the map stops at the cities. From near, the buildings come too, from files of their own: seen from above, or
// standing. The ground stays as it is then, and only what is above it is drawn higher: every point is still where it was.

/** Writes on a map only where nothing is under. `take`: what is there already, as [left, top, right, bottom]. */
function lettering(g) {
  // by squares of the screen: each name only looks around itself
  const taken = new Map(), squares = (a, b, c, d) => { const all = []; for (let x = Math.floor(a / 48); x <= c / 48; x++) for (let y = Math.floor(b / 48); y <= d / 48; y++) all.push(x * 4096 + y); return all; };
  const take = b => { for (const s of squares(...b)) if (taken.has(s)) taken.get(s).push(b); else taken.set(s, [b]); };
  const free = (x, y, w) => !squares(x, y - 7, x + w, y + 7).some(s => taken.get(s)?.some(b => x < b[2] && x + w > b[0] && y - 7 < b[3] && y + 7 > b[1]));
  const write = (text, x, y, w, colour) => { take([x - 4, y - 9, x + w + 4, y + 9]); g.lineWidth = 4; g.strokeStyle = "#000"; g.strokeText(text, x, y); g.fillStyle = colour; g.fillText(text, x, y); };
  return { take, free, write };
}

const streets = (() => {
const LEVELS = [8, 10, 12, 14], KEPT = 160, AGAIN = 20000, BUILT = 14;
// kinds, as in piece.rs
const WATER = 0, GREEN = 1, BORDER = 2, RIVER = 3, PATH = 4, RAIL = 5, MINOR = 6, MEDIUM = 7, MAJOR = 8, HIGHWAY = 9, VILLAGE = 10, RUNWAY = 12, TAXIWAY = 13, PIER = 14;
/** The colour of a line, how wide it is at zoom 14, and the zoom it is first seen at. */
const LOOK = { [BORDER]: ["#707070", 1, 0], [RIVER]: ["#000", 1.6, 10], [PATH]: ["#262626", 0.7, 14.2], [RAIL]: ["#2e2e2e", 0.8, 11.5], [MINOR]: ["#3a3a3a", 1, 11.5], [MEDIUM]: ["#525252", 1.4, 9.5], [MAJOR]: ["#757575", 1.7, 7], [HIGHWAY]: ["#9c9c9c", 2.1, 7], [RUNWAY]: ["#525252", 4, 0], [TAXIWAY]: ["#3a3a3a", 1.2, 0], [PIER]: ["#3a3a3a", 1.2, 0] };
/** `there`: whether this Hush has streets. `zones`: where, once asked. `pieces`: by « zoom/x/y ». */
let calm = "", stretched = false, there = false, zones = null, asking = false, failed = 0, waiting = new Set(), again = 0, noHouses = 0;
/** The zones whose streets do arrive. */
const opened = new Set();
const pieces = new Map();
/** Whether the buildings stand. */
const stand = () => api.over ?? !!memory.get("standing");
/** The screen's points in a metre of height, there: a little less than on the ground. */
const metre = v => v.degree * v.squeeze * 360 / (40075017 * v.squeeze) * 0.8;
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
function failing() { failed = Date.now(); opened.clear(); clearTimeout(again); again = setTimeout(news, AGAIN + 50); }

/** The tiles in sight at a level: the first and the last, and the size of one on the screen. */
function sight(v, z) {
  const n = 2 ** z, size_ = v.degree * v.squeeze * 360 / n, cx = x_(v.lon) * n, cy = y_(v.north) * n;
  return { n, size: size_, cx, cy, west: Math.floor(cx - v.x / size_), east: Math.floor(cx + (v.w - v.x) / size_), top: Math.max(0, Math.floor(cy - v.y / size_)), low: Math.min(n - 1, Math.floor(cy + (v.h - v.y) / size_)) };
}
const key = (z, x, y, n) => `${z}/${(x % n + n) % n}/${y}`;

/** Something came, or the choice changed: the page of the places is told, and what shows a place elsewhere. */
const news = () => { api.changed(); for (const f of [...api.also]) f(); }, found_ = () => { api.moved(); for (const f of [...api.also]) f(); };
const stance = v => `${v.lon} ${v.north} ${v.degree}`;
/** Once the view rests: what was stretched is drawn as it should be, and what is missing is asked for, the nearest to the centre first. */
async function look(v) {
  calm = stance(v);
  if (stretched) news();
  want(v);
}
async function want(v) {
  if (!said() || Date.now() - failed < AGAIN || v.degree < 160) return;
  if (!zones) {
    if (asking) return;
    asking = true;
    const list = await invoke("streets", { ask: { op: "zones" } }).catch(() => null);
    asking = false;
    if (!said()) return;
    if (list) zones = new Set(list.map(z => z.join("/"))); else failing();
    return news();
  }
  // a little before the streets, the first piece of the zone at the centre: it says whether one can go on
  const near = levelOf(zoomOf(v)), z = near || LEVELS[0], s = sight(v, z);
  if (!near) { s.west = s.east = Math.floor(s.cx); s.top = s.low = Math.floor(s.cy); }
  const rows = [], by = z - 8;
  const gather = (op, s) => { for (let y = s.top; y <= s.low; y++) {
    let row = null;
    for (let x = s.west; x <= s.east; x++) {
      const k = (op === "row" ? "" : "b") + key(z, x, y, s.n), at = (x % s.n + s.n) % s.n, missing = !pieces.has(k) && !waiting.has(k) && zones.has(`${at >> by}/${y >> by}`);
      if (!missing) { row = null; continue; }
      if (row && row.east === at - 1) { row.east = at; row.keys.push(k); } else rows.push(row = { op, z, y, west: at, east: at, keys: [k], far: Math.abs(y + 0.5 - s.cy) + (op === "row" ? 0 : 1) });
    }
  } };
  gather("row", s);
  if (zoomOf(v) >= BUILT && Date.now() - noHouses > AGAIN) gather("buildings", housesIn(v));
  rows.sort((a, b) => a.far - b.far);
  for (const { keys, far, ...ask } of rows) {
    if (waiting.size > 40) break;
    keys.forEach(k => waiting.add(k));
    invoke("streets", { ask }).then(list => {
      if (!said() || !zones) return;
      if (ask.op !== "row") return keys.forEach((k, n) => pieces.set(k, housesOf(list[n])));
      failed = 0;
      keys.forEach((k, n) => pieces.set(k, ready(list[n])));
      for (let x = ask.west; x <= ask.east; x++) opened.add(`${x >> by}/${ask.y >> by}`);
    }, () => { if (ask.op === "row") failing(); else noHouses = Date.now(); }).finally(() => { keys.forEach(k => waiting.delete(k)); news(); });
  }
}
/** The tiles whose buildings are in sight: also those just below, whose towers may reach it. */
function housesIn(v) {
  const s = sight(v, BUILT);
  if (stand()) s.low = Math.min(s.n - 1, Math.floor(s.cy + (v.h - v.y + 100 * metre(v)) / s.size));
  return s;
}
/** The buildings of a piece, made ready: their rings, what is around them, and which of their walls are only the edge of a tile. */
function housesOf(p) {
  if (!p) return { houses: [], paths: [], wide: 0 };
  const floor = new Path2D(), walls = new Path2D(), cuts = new Path2D();
  let tallest = 0;
  const houses = (p.buildings ?? []).map(([height, base, rings]) => {
    // its height is not always known: that of three floors
    const h = { height: height || base + 9, base, rings: [], x0: 1e9, y0: 1e9, x1: -1e9, y1: -1e9 };
    tallest = Math.max(tallest, h.height);
    for (const r of rings) {
      const n = r.length / 2, at = new Float32Array(r.length + 2), cut = new Uint8Array(n);
      let x = 0, y = 0;
      for (let i = 0; i < n; i++) {
        at[2 * i] = x += r[2 * i]; at[2 * i + 1] = y += r[2 * i + 1];
        h.x0 = Math.min(h.x0, x); h.x1 = Math.max(h.x1, x); h.y0 = Math.min(h.y0, y); h.y1 = Math.max(h.y1, y);
        if (i) floor.lineTo(x, y); else floor.moveTo(x, y);
      }
      floor.closePath();
      at[2 * n] = at[0]; at[2 * n + 1] = at[1];
      for (let i = 0; i < n; i++) {
        const [a, b, c, d] = at.subarray(2 * i, 2 * i + 4);
        cut[i] = a === c && a % 2048 === 0 || b === d && b % 2048 === 0 ? 1 : 0;
        const to = cut[i] ? cuts : walls;
        to.moveTo(a, b); to.lineTo(c, d);
      }
      h.rings.push([at, cut]);
    }
    return h;
  });
  return { houses, tallest, floor, walls, cuts, paths: pathsOf(p), wide: 0 };
}
/** `up`: the points of the screen in a metre, 0 when seen from above. */
function drawHouses(g, p, zoom, k, up, left, top, wide, high) {
  const by = wide / 4096, tall = Math.ceil(p.tallest * up), W = g.canvas.width, H = g.canvas.height;
  // what stands is only drawn higher: it stays in its column
  g.beginPath(); g.rect(left, top - tall, wide, high + tall); g.clip();
  g.lineJoin = "round";
  g.setTransform(by, 0, 0, by, left, top);
  lines(g, p, zoom, k, by);
  if (!up) {
    g.fillStyle = g.strokeStyle = "#0b0b0b";
    g.lineWidth = k / by;
    g.fill(p.floor); g.stroke(p.cuts);
    g.strokeStyle = "#484848";
    g.lineWidth = 0.8 * k / by;
    g.stroke(p.walls);
    return;
  }
  g.setTransform(1, 0, 0, 1, 0, 0);
  g.lineWidth = 0.8 * k;
  for (const h of p.houses) {
    const rise = h.height * up, foot = h.base * up;
    if (left + h.x1 * by < 0 || left + h.x0 * by > W || top + h.y1 * by - foot < 0 || top + h.y0 * by - rise > H) continue;
    const west = new Path2D(), east = new Path2D(), roof = new Path2D(), edge = new Path2D(), seam = new Path2D();
    for (const [at, cut] of h.rings) {
      for (let i = 0; i < cut.length; i++) {
        const a = left + at[2 * i] * by, b = top + at[2 * i + 1] * by, c = left + at[2 * i + 2] * by, d = top + at[2 * i + 3] * by;
        if (i) roof.lineTo(a, b - rise); else roof.moveTo(a, b - rise);
        const to = cut[i] ? seam : edge;
        to.moveTo(a, b - rise); to.lineTo(c, d - rise);
        // the walls that look south: the others are behind
        if (c >= a || cut[i]) continue;
        const w = d < b ? west : east;
        w.moveTo(a, b - foot); w.lineTo(c, d - foot); w.lineTo(c, d - rise); w.lineTo(a, b - rise); w.closePath();
      }
      roof.closePath();
    }
    g.fillStyle = "#161616"; g.fill(west);
    g.fillStyle = "#050505"; g.fill(east);
    g.fillStyle = g.strokeStyle = "#1f1f1f"; g.fill(roof); g.stroke(seam);
    g.strokeStyle = "#666"; g.stroke(edge);
  }
}

/** A piece made ready to be drawn. */
function ready(p) {
  if (!p) return { paths: [], labels: [], places: [], wide: 0 };
  return { paths: pathsOf(p), labels: p.labels, places: p.places, wide: 0 };
}
function pathsOf(p) {
  return p.lines.map(([kind, lines]) => {
    const path = new Path2D();
    for (const l of lines) {
      let x = l[0], y = l[1];
      path.moveTo(x, y);
      for (let i = 2; i < l.length; i += 2) path.lineTo(x += l[i], y += l[i + 1]);
      if (kind <= GREEN) path.closePath();
    }
    return [kind, path];
  });
}

/**
 * The land, in dots as on the globe: on squares of the world, so that they follow it, with those between them as one
 * comes closer. `x`, `y`: the corner of a tile, or of the world. `world`: its width. All in points of the screen.
 */
function dots(g, k, x, y, world, left, top, right, low, light) {
  const deep = Math.log2(world / (15 * k)), wide = world / 2 ** Math.floor(deep), side = 1.9 * k, more = deep - Math.floor(deep);
  for (const [half, alpha] of [[0, 1], [1, more]]) {
    if (alpha < 0.05) continue;
    const step = half ? wide / 2 : wide;
    g.beginPath();
    for (let j = Math.ceil((top - side - y) / step); y + j * step < low + side; j++) for (let i = Math.ceil((left - side - x) / step); x + i * step < right + side; i++) {
      if (half && !(i & 1 || j & 1)) continue;
      g.rect(x + i * step - side / 2, y + j * step - side / 2, side, side);
    }
    g.fillStyle = `rgba(255, 255, 255, ${0.22 * alpha * light})`;
    g.fill();
  }
}

/** Draws one piece, in points of the screen. `world`: the width of the world. */
function one(g, p, zoom, k, left, top, wide, high, world, bare = false) {
  const by = wide / 4096;
  g.beginPath(); g.rect(left, top, wide, high); g.clip();
  g.fillStyle = "#000";
  g.fillRect(left, top, wide, high);
  if (!bare) dots(g, k, left, top, world, Math.max(0, left), Math.max(0, top), Math.min(g.canvas.width, left + wide), Math.min(g.canvas.height, top + high), 1);
  g.setTransform(by, 0, 0, high / 4096, left, top);
  g.lineJoin = "round";
  for (const [kind, path] of p.paths) {
    if (kind <= GREEN) {
      // the shore first: where two waters meet, the one covers the line of the other
      if (kind === WATER) { g.strokeStyle = "#5c5c5c"; g.lineWidth = 1.6 * k / by; g.stroke(path); }
      g.fillStyle = kind === WATER ? "#000" : "rgba(255, 255, 255, 0.045)";
      g.fill(path);
    }
  }
  lines(g, p, zoom, k, by);
}
function lines(g, p, zoom, k, by) {
  for (const [kind, path] of p.paths) {
    if (kind <= GREEN) continue;
    const [colour, wide_, from_] = LOOK[kind];
    if (zoom < from_) continue;
    g.strokeStyle = colour;
    g.lineWidth = Math.max(0.6, wide_ * 1.55 ** (zoom - 14)) * k / by;
    g.stroke(path);
  }
}

/**
 * Moving the map does not draw a piece again: its last picture is moved, or stretched until the view rests.
 * `above`: what it needs over its tile.
 */
function picture(g, p, left, top, wide, high, above, k, moves, clear, paint) {
  g.save();
  g.setTransform(1, 0, 0, 1, 0, 0);
  const grown = p.picture ? wide / p.wide : 0;
  if (Math.abs(wide - p.wide) > 1 && !(moves && grown > 0.6 && grown < 1.7)) {
    p.picture = null;
    p.wide = 0;
    // so large that little of it is in sight
    if (wide < 1100 * k && above < 1100 * k) {
      p.picture = Object.assign(document.createElement("canvas"), { width: wide, height: high + above });
      p.wide = wide;
      p.above = above / wide;
      paint(p.picture.getContext("2d", { alpha: clear }), 0, above);
    }
  }
  if (p.picture) {
    const over = Math.round(p.above * wide);
    stretched ||= Math.abs(wide - p.wide) > 1;
    g.drawImage(p.picture, left, top - over, wide, high + over);
  } else paint(g, left, top);
  g.restore();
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
      const wide = right - left, high = low - top;
      seen.add(p);
      picture(g, p, left, top, wide, high, 0, k, moves, false, (g, left, top) => one(g, p, zoom, k, left, top, wide, high, wide * s.n));
      if (l === z) shown.push([p, left / k, top / k, wide / 4096 / k]);
    }
  }
  if (zoom >= BUILT) {
    const s = housesIn(v), up = stand() ? metre(v) * k : 0;
    for (let y = s.top; y <= s.low; y++) for (let x = s.west; x <= s.east; x++) {
      const id = "b" + key(BUILT, x, y, s.n), p = pieces.get(id);
      if (!p?.paths.length && !p?.houses.length) continue;
      pieces.delete(id); pieces.set(id, p);
      const left = Math.round((v.x + (x - s.cx) * s.size) * k), right = Math.round((v.x + (x + 1 - s.cx) * s.size) * k), top = Math.round((v.y + (y - s.cy) * s.size) * k), low = Math.round((v.y + (y + 1 - s.cy) * s.size) * k);
      const wide = right - left, high = low - top;
      seen.add(p);
      if (p.stands !== !!up) { p.stands = !!up; p.picture = null; p.wide = 0; }
      picture(g, p, left, top, wide, high, Math.ceil(p.tallest * up), k, moves, true, (g, left, top) => drawHouses(g, p, zoom, k, up, left, top, wide, high));
    }
  }
  for (const p of pieces.values()) if (p.picture && !seen.has(p)) { p.picture = null; p.wide = 0; }
  if (pieces.size > KEPT) for (const id of pieces.keys()) { if (pieces.size <= KEPT) break; pieces.delete(id); }
  return seen.size ? { zoom, shown } : null;
}
/** The pieces under a view that are there, each with its buildings, and where it is. */
function parts(v) {
  const z = levelOf(zoomOf(v)), all = [];
  if (!z || !zones) return all;
  const s = sight(v, z);
  for (let y = s.top; y <= s.low; y++) for (let x = s.west; x <= s.east; x++) {
    const id = key(z, x, y, s.n), piece = pieces.get(id);
    if (piece) all.push({ piece, built: z === BUILT ? pieces.get("b" + id) : null, left: v.x + (x - s.cx) * s.size, top: v.y + (y - s.cy) * s.size, size: s.size });
  }
  return all;
}
/** Whether nothing more is expected there. */
function has(v) {
  const zoom = zoomOf(v), z = levelOf(zoom);
  if (!z || !zones) return false;
  const s = sight(v, z), by = z - 8;
  for (let y = s.top; y <= s.low; y++) for (let x = s.west; x <= s.east; x++) {
    const id = key(z, x, y, s.n);
    if (zones.has(`${(x % s.n + s.n) % s.n >> by}/${y >> by}`) && !(pieces.has(id) && (zoom < BUILT || pieces.has("b" + id) || Date.now() - noHouses < AGAIN))) return false;
  }
  return true;
}
/** Draws them once, for a picture that does not move. `bare`: without the dots of the land. */
function still(g, v, k, { zoom = zoomOf(v), bare = false } = {}) {
  const n = 2 ** levelOf(zoomOf(v));
  for (const t of parts(v)) {
    const left = Math.round(t.left * k), top = Math.round(t.top * k), wide = Math.round((t.left + t.size) * k) - left, high = Math.round((t.top + t.size) * k) - top;
    g.save();
    g.setTransform(1, 0, 0, 1, 0, 0);
    one(g, t.piece, Math.max(zoom, zoomOf(v)), k, left, top, wide, high, wide * n, bare);
    g.restore();
  }
}
/** Whether there are streets around a point. */
const reaches = (lat, lon) => !!zones?.has(`${Math.floor(x_(lon) * 256)}/${Math.floor(y_(Math.log(Math.tan(Math.PI / 4 + lat * Math.PI / 360)) * 180 / Math.PI) * 256)}`);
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
    g.lineWidth = 3; g.strokeStyle = "#000"; g.strokeText(n.name, -w / 2, 0);
    g.fillStyle = n.kind === RIVER ? "#6b7078" : "#8e939c"; g.fillText(n.name, -w / 2, 0);
    g.restore();
  }
}
// ── The street of an address ──
/** By street and city: « looking », « many », « none », or { at }. */
let queue = [];
const looked = new Map(), wanted = s => `${s.part}|${s.value}|${s.lat}|${s.lon}`;
/** Looks for the streets of these places in the names of the pieces around their city: what was written stays here. */
function find(list) {
  if (!said()) return;
  let more = false;
  queue = [];
  for (const s of list) {
    const k = wanted(s), was = looked.get(k);
    if (was && !(was < Date.now() - AGAIN)) continue;
    if ([...looked.values()].filter(r => r === "looking").length >= 4) { queue = list; break; }
    looked.set(k, "looking");
    more = true;
    invoke("streets", { ask: { op: "find", street: s.part, value: s.value, city: s.city ?? "", lat: s.lat, lon: s.lon, km: s.around } }).catch(() => Date.now()).then(r => {
      // the page was left, or the streets turned off
      if (looked.get(k) !== "looking") return;
      looked.set(k, r);
      // they do arrive there: one can go close to it
      if (typeof r === "object") opened.add(`${Math.floor(x_(r.at.lon) * 256)}/${Math.floor((1 - Math.asinh(Math.tan(r.at.lat * Math.PI / 180)) / Math.PI) / 2 * 256)}`);
      found_();
      find(queue);
    });
  }
  if (more) found_();
}
const found = s => { const r = looked.get(wanted(s)); return typeof r === "number" ? null : r; };
/** Nothing of what was looked at stays. */
function forget() {
  clearTimeout(again);
  looked.clear(); queue = [];
  if (!zones && !pieces.size) return;
  zones = null; failed = 0; opened.clear();
  pieces.clear();
  invoke("streets", { ask: { op: "forget" } }).catch(() => {});
}
function choose(yes) { memory.set("streets", yes); if (!yes) forget(); news(); }
/** `offered`: whether to ask, now that one is close enough to want them. */
const api = { WATER, RIVER, RAIL, MINOR, MEDIUM, HIGHWAY, also: new Set(), over: null, parts, has, still, reaches, want, read: () => !!zones, moved() {}, find, found, near: v => !!said() && !!levelOf(zoomOf(v)), dots, stand, standing(yes) { memory.set("standing", yes); news(); }, built: v => !!said() && !!zones && zoomOf(v) >= BUILT, look, lost, draw, names, most, forget, choose, there: () => there, said, offered: v => said() === null && v.degree > 250, changed() {} };
return api;
})();
