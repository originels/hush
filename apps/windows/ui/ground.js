// The drawings of the places that cards name: the land in even dots, a shape cut out of it, a trip over it, and the square
// of ground of an address or of a quarter, which turns (MapArt.swift and BlockArt.swift, on the Mac). Black and white.

const ground = (() => {
const RAD = Math.PI / 180, INK = "#f5f6f8", white = a => `rgba(255, 255, 255, ${a})`, letters = () => getComputedStyle(document.body).fontFamily;

// ── The land ──
let land = null;
/** Each outline with its country: longitudes and latitudes, and where it is. */
const readLand = () => land ??= invoke("atlas", { lang: "en" }).then(a => a.rings.map((steps, n) => {
  let x = 0, y = 0, west = 999, east = -999, south = 99, north = -99;
  const points = [];
  for (let i = 0; i < steps.length; i += 2) {
    const p = [(x += steps[i]) / 100, (y += steps[i + 1]) / 100];
    points.push(p);
    west = Math.min(west, p[0]); east = Math.max(east, p[0]); south = Math.min(south, p[1]); north = Math.max(north, p[1]);
  }
  return { country: a.owners[n], points, west, east, south, north, x: (west + east) / 2, y: (south + north) / 2, reach: Math.max(east - west, north - south) / 2 };
}), e => { land = null; throw e; });

/** A flat drawing of the Earth around a point, where every land keeps its size (Lambert). In radians, the north up. */
function flat([lon, lat]) {
  const s = Math.sin(lat * RAD), c = Math.cos(lat * RAD);
  return ([x, y]) => {
    const a = y * RAD, d = (x - lon) * RAD, k = Math.sqrt(2 / Math.max(0.02, 1 + s * Math.sin(a) + c * Math.cos(a) * Math.cos(d)));
    return [k * Math.cos(a) * Math.sin(d), k * (c * Math.sin(a) - s * Math.cos(a) * Math.cos(d))];
  };
}
function canvas(w, h) { return Object.assign(document.createElement("canvas"), { width: Math.max(1, Math.round(w)), height: Math.max(1, Math.round(h)) }); }
/** A black sheet, in points of the window. */
function start(c, w, h, k) {
  if (c.width !== Math.round(w * k) || c.height !== Math.round(h * k)) { c.width = Math.round(w * k); c.height = Math.round(h * k); }
  const g = c.getContext("2d");
  g.setTransform(k, 0, 0, k, 0, 0);
  g.globalCompositeOperation = "source-over";
  g.fillStyle = "#000";
  g.fillRect(0, 0, w, h);
  return g;
}
const circle = (g, x, y, r) => { g.beginPath(); g.arc(x, y, r, 0, 7); };
/** A place, as on the page « Lieux ». */
function point(g, x, y, r = 5) { circle(g, x, y, r + 3); g.fillStyle = "#000"; g.fill(); circle(g, x, y, r); g.fillStyle = INK; g.fill(); }
/** Somewhere around there: a dashed circle, and nothing at its middle. */
function around(g, x, y, r) {
  circle(g, x, y, r);
  g.fillStyle = white(0.1); g.fill();
  g.setLineDash([5, 4]); g.lineWidth = 1.6; g.strokeStyle = INK; g.stroke(); g.setLineDash([]);
}
function rings(all, at) {
  const p = new Path2D();
  for (const r of all) { if (r.length < 3) continue; r.forEach((q, i) => { const [x, y] = at(q); if (i) p.lineTo(x, y); else p.moveTo(x, y); }); p.closePath(); }
  return p;
}
const pairs = l => Array.from({ length: l.length >> 1 }, (_, i) => [l[2 * i], l[2 * i + 1]]);

// ── A region, a country, a continent, a time zone ──
/** Its shape alone, in dots at the same distance everywhere, with a white line around it. */
async function shape(c, w, h, k, area, { big = false, at: spot = null, ring = false } = {}) {
  const all = await readLand(), [west, south, east, north] = area.sight, middle = [(west + east) / 2, (south + north) / 2], place = flat(middle);
  const lit = new Map();
  for (const r of all) if (Math.abs(r.x - middle[0]) <= (east - west) / 2 + r.reach && Math.abs(r.y - middle[1]) <= (north - south) / 2 + r.reach && Math.abs(r.x - middle[0]) < 175) lit.set(r.country, [...lit.get(r.country) ?? [], r.points]);
  const parts = [...area.countries.filter(c => lit.has(c)).map(c => ({ land: lit.get(c) })), ...area.cuts.filter(c => lit.has(c.country)).map(c => ({ land: lit.get(c.country), cut: c.rings.map(pairs) }))];
  // how large it may be: what is lit, inside of what is looked at
  let x0 = 9, y0 = 9, x1 = -9, y1 = -9;
  const hold = ([x, y]) => { x0 = Math.min(x0, x); x1 = Math.max(x1, x); y0 = Math.min(y0, y); y1 = Math.max(y1, y); };
  for (const p of parts) if (!p.cut) for (const r of p.land) for (const q of r) if (q[0] >= west - 0.01 && q[0] <= east + 0.01 && q[1] >= south - 0.01 && q[1] <= north + 0.01) hold(place(q));
  // of a country that is cut, only the part that is in it: looked for on a small drawing
  const cuts = parts.filter(p => p.cut);
  if (cuts.length) {
    let a = 9, b = 9, d = -9, e = -9;
    for (const p of cuts) for (const r of p.cut) for (const q of r) { const [x, y] = place(q); a = Math.min(a, x); d = Math.max(d, x); b = Math.min(b, y); e = Math.max(e, y); }
    const n = 360, by = Math.max(d - a, e - b, 1e-6) / n, s = canvas(n, n), g = s.getContext("2d", { willReadFrequently: true }), to = q => { const [x, y] = place(q); return [(x - a) / by, (y - b) / by]; };
    for (const p of cuts) { g.save(); g.clip(rings(p.cut, to), "evenodd"); g.fill(rings(p.land, to), "evenodd"); g.restore(); }
    const seen = g.getImageData(0, 0, n, n).data;
    for (let j = 0; j < n; j++) for (let i = 0; i < n; i++) if (seen[(j * n + i) * 4 + 3] > 127) { hold([a + i * by, b + j * by]); hold([a + (i + 1) * by, b + (j + 1) * by]); }
  }
  if (x0 > x1) for (let i = 0; i <= 8; i++) for (const y of [south, north]) hold(place([west + (east - west) * i / 8, y]));
  const pad = big ? 64 : 12, s = Math.min((w - 2 * pad) / Math.max(1e-6, x1 - x0), (h - 2 * pad) / Math.max(1e-6, y1 - y0));
  const at = q => { const [x, y] = place(q); return [w / 2 + (x - (x0 + x1) / 2) * s, h / 2 - (y - (y0 + y1) / 2) * s]; };
  const g = start(c, w, h, k), form = canvas(w * k, h * k), f = form.getContext("2d");
  f.setTransform(k, 0, 0, k, 0, 0);
  const paths = parts.map(p => [rings(p.land, at), p.cut && rings(p.cut, at)]);
  for (const [l, cut] of paths) { f.save(); if (cut) f.clip(cut, "evenodd"); f.fill(l, "evenodd"); f.restore(); }
  // what is lit, a little larger and white, then itself in black: the line around it
  const line = canvas(w * k, h * k), o = line.getContext("2d"), thick = (big ? 1.5 : 1) * k;
  for (let i = 0; i < 20; i++) o.drawImage(form, thick * Math.cos(i * Math.PI / 10), thick * Math.sin(i * Math.PI / 10));
  o.globalCompositeOperation = "source-in"; o.fillStyle = INK; o.fillRect(0, 0, line.width, line.height);
  o.globalCompositeOperation = "destination-out"; o.drawImage(form, 0, 0);
  if (parts.length > 1) { g.strokeStyle = white(0.28); g.lineWidth = big ? 0.9 : 0.6; for (const [l, cut] of paths) { g.save(); if (cut) g.clip(cut, "evenodd"); g.stroke(l); g.restore(); } }
  const gap = big ? 8.5 : 5.4, r = big ? 1.25 : 0.82;
  f.globalCompositeOperation = "source-in";
  const spots = canvas(w * k, h * k), d = spots.getContext("2d");
  d.setTransform(k, 0, 0, k, 0, 0);
  d.fillStyle = white(0.62);
  for (let y = gap; y < h; y += gap) for (let x = gap; x < w; x += gap) { circle(d, x, y, r); d.fill(); }
  d.setTransform(1, 0, 0, 1, 0, 0);
  d.globalCompositeOperation = "destination-in";
  d.drawImage(form, 0, 0);
  g.setTransform(1, 0, 0, 1, 0, 0);
  g.drawImage(spots, 0, 0);
  g.drawImage(line, 0, 0);
  g.setTransform(k, 0, 0, k, 0, 0);
  if (spot) { const [x, y] = at(spot); if (ring) around(g, x, y, big ? 34 : 17); else point(g, x, y, big ? 6 : 4); }
}

// ── A trip ──
const ball = ([x, y]) => [Math.cos(y * RAD) * Math.cos(x * RAD), Math.cos(y * RAD) * Math.sin(x * RAD), Math.sin(y * RAD)];
const angle = (a, b) => { const p = ball(a), q = ball(b); return Math.acos(Math.min(1, Math.max(-1, p[0] * q[0] + p[1] * q[1] + p[2] * q[2]))); };
function between(a, b, t) {
  const w = Math.max(1e-9, angle(a, b)), p = ball(a), q = ball(b), m = Math.sin((1 - t) * w) / Math.sin(w), n = Math.sin(t * w) / Math.sin(w), v = p.map((x, i) => x * m + q[i] * n);
  return [Math.atan2(v[1], v[0]) / RAD, Math.asin(Math.min(1, Math.max(-1, v[2]))) / RAD];
}
const FLAT = { turn: 0, lean: Math.PI / 2 };
/** Its line over the land, seen from above, or leaning, with the flight that rises. `air`: the shortest way on the globe;
 *  otherwise the real road is not known, and the line is dashed. */
function trip(stops, air) {
  const spots = stops.map(s => [s.lon, s.lat]), first = spots[0], last = spots.at(-1), same = first.join() === last.join();
  if (spots.length < 2 || spots.every(p => p.join() === first.join())) return null;
  const middle = [between(first, same ? spots[spots.length >> 1] : last, 0.5)[0], (first[1] + last[1]) / 2], place = flat(middle), line = [];
  let far = 0, back = null;
  for (let n = 1; n < spots.length; n++) {
    const w = angle(spots[n - 1], spots[n]);
    far += w * 6371;
    for (let i = line.length ? 1 : 0; i <= 60; i++) line.push([...place(between(spots[n - 1], spots[n], i / 60)), air ? Math.sin(Math.PI * i / 60) * w * 0.3 : 0]);
  }
  const ends = new Set([stops[0].country, stops.at(-1).country].filter(Boolean));
  function frame(w, h, look, big) {
    const isFlat = look === FLAT, [ct, st, cl, sl] = [Math.cos(look.turn), Math.sin(look.turn), Math.cos(look.lean), isFlat ? 1 : Math.sin(look.lean)];
    const raw = ([x, y, z]) => [x * ct - y * st, (x * st + y * ct) * sl + (isFlat ? 0 : z * cl)];
    const all = line.map(raw), xs = all.map(p => p[0]), ys = all.map(p => p[1]), x0 = Math.min(...xs), x1 = Math.max(...xs), y0 = Math.min(...ys), y1 = Math.max(...ys);
    // the size does not change while one turns it
    const mx = (line[0][0] + line.at(-1)[0]) / 2, my = (line[0][1] + line.at(-1)[1]) / 2, wide = isFlat ? x1 - x0 : 2 * Math.max(...line.map(p => Math.hypot(p[0] - mx, p[1] - my)));
    const px = big ? w * 0.2 : 38, py = big ? h * 0.24 : 32, s = Math.min((w - 2 * px) / Math.max(0.004, wide), (h - 2 * py) / Math.max(0.004, isFlat ? y1 - y0 : wide * sl)), m = [(x0 + x1) / 2, (y0 + y1) / 2];
    return { w, h, sl, s, m, isFlat, at: p => { const [x, y] = raw(p); return [w / 2 + (x - m[0]) * s, h / 2 - (y - m[1]) * s]; } };
  }
  /** The land around, on the sheet, and where there is some, seen from above. Made once for this far. */
  async function under(reach) {
    if (back && back.reach >= reach) return back;
    const all = [];
    for (const r of await readLand()) {
      let near = 9, off = 0;
      for (let i = 0; i < r.points.length; i += Math.max(1, r.points.length >> 5)) { const a = angle(middle, r.points[i]); near = Math.min(near, a); off = Math.max(off, a); }
      if (near <= reach * 1.35 + 0.12 && off <= 2.7) all.push({ lit: ends.has(r.country), points: r.points.map(place) });
    }
    const n = 1100, g = canvas(n, n).getContext("2d", { willReadFrequently: true });
    g.fillStyle = "#000"; g.fillRect(0, 0, n, n);
    for (const lit of [false, true]) { g.fillStyle = lit ? "#fff" : "#787878"; for (const r of all) if (r.lit === lit) g.fill(rings([r.points], ([x, y]) => [(x / reach + 1) / 2 * n, (1 - y / reach) / 2 * n])); }
    const data = g.getImageData(0, 0, n, n).data, map = new Uint8Array(n * n);
    for (let i = 0; i < map.length; i++) map[i] = data[4 * i];
    return back = { reach, n, map, all };
  }
  async function draw(c, f, k, big) {
    const reach = Math.min(1.95, Math.hypot(f.w, f.h / f.sl) / 2 / f.s + Math.hypot(f.m[0], f.m[1] / f.sl)), { n, map, all, reach: held } = await under(f.isFlat ? reach : Math.min(1.95, reach * 1.25)), g = start(c, f.w, f.h, k);
    g.lineJoin = "round";
    for (const lit of [false, true]) {
      g.strokeStyle = white(lit ? 0.62 : 0.2); g.lineWidth = big ? 1 : 0.8;
      g.beginPath();
      for (const r of all) {
        if (r.lit !== lit) continue;
        let x = 1e9, y = 1e9, any = false;
        for (const p of r.points) { const q = f.at([p[0], p[1], 0]); if (Math.abs(q[0] - x) + Math.abs(q[1] - y) < 0.8) continue; if (any) g.lineTo(...q); else g.moveTo(...q); any = true; [x, y] = q; }
        if (any) g.closePath();
      }
      g.stroke();
    }
    const gap = (big ? 8.5 : 5.4) / f.s, m = Math.ceil(reach / gap), r = big ? 1.25 : 0.82, tall = r * Math.max(0.55, f.sl);
    for (const lit of [false, true]) {
      g.fillStyle = white(lit ? 0.62 : 0.24);
      g.beginPath();
      for (let j = -m; j <= m; j++) for (let i = -m; i <= m; i++) {
        const x = i * gap, y = j * gap, X = Math.floor((x / held + 1) / 2 * n), Y = Math.floor((1 - y / held) / 2 * n);
        if (X < 0 || Y < 0 || X >= n || Y >= n) continue;
        const v = map[Y * n + X];
        if (v <= 60 || v > 180 !== lit) continue;
        const [a, b] = f.at([x, y, 0]);
        if (a < -3 || b < -3 || a > f.w + 3 || b > f.h + 3) continue;
        g.moveTo(a + r, b); g.ellipse(a, b, r, tall, 0, 0, 7);
      }
      g.fill();
    }
    const way = (points, colour, wide, dash = []) => { g.strokeStyle = colour; g.lineWidth = wide; g.lineCap = dash.length ? "butt" : "round"; g.setLineDash(dash); g.beginPath(); points.forEach((p, i) => i ? g.lineTo(...p) : g.moveTo(...p)); g.stroke(); g.setLineDash([]); };
    const at = line.map(f.at);
    if (air && !f.isFlat) way(line.map(p => f.at([p[0], p[1], 0])), white(0.35), big ? 1.2 : 0.8, [2, 4]);
    way(at, "#000", big ? 7 : 5);
    way(at, INK, big ? 2.2 : 1.6, air ? [] : big ? [7, 5] : [4.5, 3.2]);
    const marks = spots.map(s => f.at([...place(s), 0])), end = i => i === 0 || i === marks.length - 1, size_ = i => (big ? 6.5 : 4.6) * (end(i) ? 1 : 0.62);
    marks.forEach(([x, y], i) => {
      const r = size_(i);
      circle(g, x, y, r + (big ? 3 : 2.2)); g.fillStyle = "#000"; g.fill();
      circle(g, x, y, r);
      if (i) { g.fillStyle = "#fff"; g.fill(); } else { g.strokeStyle = "#fff"; g.lineWidth = big ? 2.4 : 1.8; g.stroke(); }
    });
    g.textAlign = "center"; g.textBaseline = "alphabetic"; g.lineJoin = "round";
    marks.forEach(([x, y], i) => {
      if (!end(i) && !big) return;
      const points = big ? end(i) ? 14 : 12 : 10.5, r = size_(i), name = stops[i].name;
      g.font = `600 ${points}px ${letters()}`;
      const wide = g.measureText(name).width, over = end(i) && y < marks[i ? 0 : marks.length - 1][1] - (big ? 60 : 26);
      const X = Math.max(wide / 2 + 8, Math.min(f.w - wide / 2 - 8, x)), Y = over ? y - r - (big ? 11 : 8) : y + r + points + (big ? 7 : 4);
      g.lineWidth = 4; g.strokeStyle = "#000"; g.strokeText(name, X, Y);
      g.fillStyle = end(i) ? INK : "#a8adb5"; g.fillText(name, X, Y);
    });
  }
  /** Where the traveller is, from 0 to 1. */
  const along = (f, t) => { const n = t * (line.length - 1), i = Math.min(line.length - 2, Math.max(0, Math.floor(n))); return f.at(line[i].map((a, j) => a + (line[i + 1][j] - a) * (n - i))); };
  return { km: far, frame, draw, along };
}

// ── The square of ground ──
const ROUND = 0.2, DEEP = -0.13, LEAN = 0.62;
/** A flat view of the streets: `degree` is what a degree of latitude takes, there. */
function view(lat, lon, w, h, degree) { return { w, h, x: w / 2, y: h / 2, lon, lat, north: Math.log(Math.tan(Math.PI / 4 + lat * RAD / 2)) / RAD, degree, squeeze: Math.cos(lat * RAD) }; }
/** The same, at a zoom of the usual maps of the Web. */
const zoomed = (lat, lon, zoom, w, h) => view(lat, lon, w, h, 2 ** zoom * 512 / 360 / Math.cos(lat * RAD));
/** The one that holds a square, large enough to be drawn from the nearest pieces, with their buildings. `half`: the degrees of latitude from its middle to a side. */
function over({ lat, lon, half }) { const n = Math.max(440, 2 ** 14.02 * 512 / 360 / Math.cos(lat * RAD) * 2 * half); return view(lat, lon, n, n, n / 2 / half); }
const area = p => p.reduce((s, a, i) => { const b = p[(i + 1) % p.length]; return s + a[0] * b[1] - b[0] * a[1]; }, 0) / 2;
function within(r, [x, y]) {
  let on = false;
  for (let i = 0, j = r.length - 1; i < r.length; j = i++) if (r[i][1] > y !== r[j][1] > y && x < (r[j][0] - r[i][0]) * (y - r[i][1]) / (r[j][1] - r[i][1]) + r[i][0]) on = !on;
  return on;
}
const holds = ([x, y]) => { const a = Math.abs(x), b = Math.abs(y); return a <= 1 && b <= 1 && (a < 1 - ROUND || b < 1 - ROUND || Math.hypot(a - 1 + ROUND, b - 1 + ROUND) <= ROUND); };
/** Without the points that are said twice. */
function unique(r) {
  const out = r.filter((p, i) => !i || Math.hypot(p[0] - r[i - 1][0], p[1] - r[i - 1][1]) > 1e-6);
  while (out.length > 1 && Math.hypot(out[0][0] - out.at(-1)[0], out[0][1] - out.at(-1)[1]) < 1e-6) out.pop();
  return out;
}
/** The streets on the ground, without the dots of the land. `strong`: brighter, when nothing else is on it. */
function picture(v, strong) {
  const c = canvas(1024, 1024), g = c.getContext("2d");
  g.fillStyle = "#000"; g.fillRect(0, 0, 1024, 1024);
  streets.still(g, v, 1024 / v.w, { zoom: 14.6, bare: true });
  if (!strong) return c;
  const twice = canvas(1024, 1024), t = twice.getContext("2d");
  t.drawImage(c, 0, 0); t.globalCompositeOperation = "lighter"; t.drawImage(c, 0, 0);
  return twice;
}
const cornersOf = (r, { left, top, size }, n) => Array.from({ length: (r.length >> 1) - 1 }, (_, i) => [(left + r[2 * i] * size / 4096) / n * 2 - 1, 1 - (top + r[2 * i + 1] * size / 4096) / n * 2]);
/** The houses around a point. */
function houses(p) {
  const v = over(p), lift = 1 / 111320 / p.half, solids = [];
  for (const t of streets.parts(v)) for (const h of t.built?.houses ?? []) {
    const all = h.rings.map(([at]) => unique(cornersOf(at, t, v.w))).filter(r => r.length > 2);
    if (all.length && all[0].every(holds)) solids.push({ rings: all, low: h.base * lift, high: h.height * lift });
  }
  return { picture: picture(v, false), solids, blocks: false, edges: [], outline: [], point: true };
}

// ── A quarter: up to half way to the others that have a name, following its streets ──
/** White where one can build, black on the streets and the water. From 0 to 1, the first line at the north. */
function field(v, n, wide) {
  const g = canvas(n, n).getContext("2d", { willReadFrequently: true }), by = n / v.w;
  g.fillStyle = "#fff"; g.fillRect(0, 0, n, n);
  g.fillStyle = g.strokeStyle = "#000"; g.lineCap = g.lineJoin = "round";
  for (const { piece, left, top, size } of streets.parts(v)) {
    const k = size * by / 4096;
    g.save();
    g.beginPath(); g.rect(left * by - 1, top * by - 1, size * by + 2, size * by + 2); g.clip();
    g.translate(left * by, top * by); g.scale(k, k);
    for (const [kind, path] of piece.paths) {
      const w = wide(kind);
      if (kind === streets.WATER) g.fill(path); else if (w) { g.lineWidth = Math.max(2, w) / k; g.stroke(path); }
    }
    g.restore();
  }
  const data = g.getImageData(0, 0, n, n).data, out = new Float32Array(n * n);
  for (let i = 0; i < out.length; i++) out[i] = data[4 * i] / 255;
  return out;
}
/** The parts that hold together: the number of each point's (0: none), how large each is, and its middle. */
function clumps(on, n) {
  const label = new Int32Array(n * n), sizes = [], middles = [], stack = new Int32Array(n * n);
  for (let s = 0; s < on.length; s++) {
    if (!on[s] || label[s]) continue;
    const id = sizes.length + 1;
    let top = 1, size = 0, a = 0, b = 0;
    label[s] = id; stack[0] = s;
    while (top) {
      const k = stack[--top], x = k % n, y = (k - x) / n;
      size++; a += x; b += y;
      const add = q => { if (on[q] && !label[q]) { label[q] = id; stack[top++] = q; } };
      if (x + 1 < n) add(k + 1); if (x) add(k - 1); if (y + 1 < n) add(k + n); if (y) add(k - n);
    }
    sizes.push(size); middles.push([a / size / n * 2 - 1, 1 - b / size / n * 2]);
  }
  return { label, sizes, middles };
}
/** The largest part, without the holes inside of it. */
function largest(on, n) {
  const { label, sizes } = clumps(on, n);
  if (!sizes.length) return on;
  const id = sizes.indexOf(Math.max(...sizes)) + 1, out = clumps(label.map(l => l !== id), n).label, edge = out[0];
  return Float32Array.from(out, l => l === edge && edge ? 0 : 1);
}
function blurred(f, n, r) {
  let a = f;
  for (const step of [1, n]) {
    const o = new Float32Array(n * n);
    for (let j = 0; j < n; j++) for (let i = 0; i < n; i++) {
      const p = step === 1 ? i : j;
      if (p < r || p >= n - r) continue;
      let t = 0;
      for (let k = -r; k <= r; k++) t += a[j * n + i + k * step];
      o[j * n + i] = t / (2 * r + 1);
    }
    a = o;
  }
  return a;
}
const TURNS = [[], [[3, 2]], [[2, 1]], [[3, 1]], [[1, 0]], [[3, 0], [1, 2]], [[2, 0]], [[3, 0]], [[0, 3]], [[0, 2]], [[0, 1], [2, 3]], [[0, 1]], [[1, 3]], [[1, 2]], [[2, 3]], []];
/** The lines where the picture passes one half, from -1 to 1. */
function contours(f, n) {
  const next = new Map(), spot = new Map(), m = (a, b) => a === b ? 0.5 : a / (a - b), out = [];
  for (let j = 0; j < n - 1; j++) for (let i = 0; i < n - 1; i++) {
    const o = j * n + i, a = f[o] - 0.5, b = f[o + 1] - 0.5, c = f[o + n + 1] - 0.5, d = f[o + n] - 0.5, k = (a > 0 ? 8 : 0) + (b > 0 ? 4 : 0) + (c > 0 ? 2 : 0) + (d > 0 ? 1 : 0);
    if (!k || k === 15) continue;
    const side = e => e === 0 ? o * 2 : e === 2 ? (o + n) * 2 : e === 3 ? o * 2 + 1 : o * 2 + 3;
    const at = e => e === 0 ? [i + m(a, b), j] : e === 1 ? [i + 1, j + m(b, c)] : e === 2 ? [i + m(d, c), j + 1] : [i, j + m(a, d)];
    for (const [s, t] of TURNS[k]) { spot.set(side(s), at(s)); spot.set(side(t), at(t)); next.set(side(s), side(t)); }
  }
  for (const first of [...next.keys()]) {
    const r = [];
    for (let k = first, to; (to = next.get(k)) !== undefined; k = to) { next.delete(k); const p = spot.get(k); r.push([p[0] / n * 2 - 1, 1 - p[1] / n * 2]); }
    if (r.length > 8) out.push(r);
  }
  return out;
}
/** Only the points where it turns. */
function thin(p, e) {
  if (p.length < 5) return p;
  const off = (a, b) => Math.hypot(a[0] - b[0], a[1] - b[1]), far = p.reduce((m, q, i) => off(q, p[0]) > off(p[m], p[0]) ? i : m, 0);
  if (!far) return p;
  const cut = l => {
    if (l.length < 3) return l;
    const a = l[0], b = l.at(-1), d = [b[0] - a[0], b[1] - a[1]], long = Math.max(1e-12, d[0] ** 2 + d[1] ** 2);
    let most = 0, at = 0;
    for (let i = 1; i < l.length - 1; i++) { const t = Math.min(1, Math.max(0, ((l[i][0] - a[0]) * d[0] + (l[i][1] - a[1]) * d[1]) / long)), w = off(l[i], [a[0] + d[0] * t, a[1] + d[1] * t]); if (w > most) { most = w; at = i; } }
    return most < e ? [a, b] : [...cut(l.slice(0, at + 1)).slice(0, -1), ...cut(l.slice(at))];
  };
  return [...cut(p.slice(0, far + 1)).slice(0, -1), ...cut([...p.slice(far), p[0]]).slice(0, -1)];
}
/** `beside`: where the others are, longitudes and latitudes. None: its limits cannot be told. */
function quarter({ lat, lon, half: reach }, beside) {
  const v = over({ lat, lon, half: reach }), n = 640, { squeeze, north } = v, mercator = y => Math.log(Math.tan(Math.PI / 4 + y * RAD / 2)) / RAD;
  if (!streets.parts(v).length) return null;
  const others = beside.map(([x, y]) => [(x - lon) * squeeze / reach, (mercator(y) - north) * squeeze / reach]);
  const isStreet = (k, from) => k >= from && k <= streets.HIGHWAY || k === streets.RIVER;
  const { label, sizes, middles } = clumps(field(v, n, k => isStreet(k, streets.MINOR) || k === streets.RAIL ? 3 : 0).map(x => x > 0.5 ? 1 : 0), n), mine = new Set();
  middles.forEach((m, i) => { const far = Math.hypot(...m); if (sizes[i] > 12 && sizes[i] < n * n / 5 && far < 0.92 && !others.some(o => Math.hypot(o[0] - m[0], o[1] - m[1]) < far)) mine.add(i + 1); });
  if (!mine.size) return null;
  // together again over the streets between them
  let on = Float32Array.from(label, l => mine.has(l) ? 1 : 0);
  on = blurred(on, n, 5).map(x => x > 0.22 ? 1 : 0);
  on = blurred(on, n, 5).map(x => x > 0.72 ? 1 : 0);
  const smooth = blurred(blurred(largest(on, n), n, 2), n, 2), size_ = r => Math.abs(area(r)), biggest = l => l.reduce((m, r) => size_(r) > size_(m) ? r : m, l[0]);
  const main = biggest(contours(smooth, n).map(r => thin(r, 0.012)).filter(r => r.length > 2));
  if (!main) return null;
  const xs = main.map(p => p[0]), ys = main.map(p => p[1]), x0 = Math.min(...xs), x1 = Math.max(...xs), y0 = Math.min(...ys), y1 = Math.max(...ys), c = [(x0 + x1) / 2, (y0 + y1) / 2], half = Math.max(x1 - x0, y1 - y0) / 2 * 1.2;
  const back = ([x, y]) => [lon + x * reach / squeeze, (2 * Math.atan(Math.exp((north + y * reach / squeeze) * RAD)) - Math.PI / 2) / RAD], at = back(c), local = p => [(p[0] - c[0]) / half, (p[1] - c[1]) / half];
  // its blocks: cut by the large streets only, so that they are still seen when it is small
  let cut = field(v, n, k => k >= streets.MEDIUM && isStreet(k, streets.MEDIUM) ? 9 : k === streets.RIVER ? 2 : 0).map((x, i) => smooth[i] > 0.5 ? x : 0);
  cut = blurred(blurred(cut, n, 2), n, 1);
  const all = contours(cut, n).map(r => thin(r, 0.006)).filter(r => r.length > 2);
  if (!all.length) return null;
  const sign = area(biggest(all)) < 0 ? -1 : 1, solids = all.filter(r => area(r) * sign > 0.004 * half * half), holes = all.filter(r => area(r) * sign < -0.004 * half * half);
  // as high as its houses are, on average, and more: so far, they would not be seen
  const weight = solids.map(() => 0), sum = solids.map(() => 0);
  for (const t of streets.parts(v)) for (const h of t.built?.houses ?? []) {
    const m = [(t.left + (h.x0 + h.x1) / 2 * t.size / 4096) / v.w * 2 - 1, 1 - (t.top + (h.y0 + h.y1) / 2 * t.size / 4096) / v.w * 2], i = solids.findIndex(r => within(r, m)), a = (h.x1 - h.x0) * (h.y1 - h.y0);
    if (i >= 0) { weight[i] += a; sum[i] += h.height * a; }
  }
  const place = { lat: at[1], lon: at[0], half: reach * half }, lift = 1 / 111320 / place.half * Math.min(12, Math.max(2.3, place.half / 0.0021 * 1.6));
  const blocks = solids.map((r, i) => ({ rings: [r, ...holes.filter(h => within(r, h[0]))].map(r => r.map(local)), low: 0, high: Math.min(0.3, Math.max(0.07, weight[i] ? sum[i] / weight[i] * lift : 0.12)) }));
  return { picture: picture(over(place), true), solids: blocks, blocks: true, edges: [main.map(local)], outline: [main.map(back)], point: false };
}

// ── What draws the square ──
/** A roof cut into triangles; a yard is joined to the outer ring first. */
function triangles(all) {
  let p = area(all[0]) < 0 ? [...all[0]].reverse() : all[0];
  for (const hole of all.slice(1)) {
    if (hole.length < 3) continue;
    const q = area(hole) > 0 ? [...hole].reverse() : hole;
    let best = Infinity, a = 0, b = 0;
    p.forEach((u, i) => q.forEach((w, j) => { const d = (u[0] - w[0]) ** 2 + (u[1] - w[1]) ** 2; if (d < best) [best, a, b] = [d, i, j]; }));
    p = [...p.slice(0, a + 1), ...q.slice(b), ...q.slice(0, b + 1), ...p.slice(a)];
  }
  const ix = p.map((_, i) => i), out = [], turn = (a, b, c) => (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0]);
  for (let miss = 0, i = 0; ix.length > 3 && miss < ix.length;) {
    const n = ix.length, u = ix[(i + n - 1) % n], v = ix[i % n], w = ix[(i + 1) % n], a = p[u], b = p[v], c = p[w], t = turn(a, b, c), is = (q, r) => q[0] === r[0] && q[1] === r[1];
    if (t < 0 || t > 0 && ix.some(k => { const q = p[k]; return !is(q, a) && !is(q, b) && !is(q, c) && turn(a, b, q) >= 0 && turn(b, c, q) >= 0 && turn(c, a, q) >= 0; })) { i = (i + 1) % n; miss++; continue; }
    if (t > 0) out.push(u, v, w);
    ix.splice(i % n, 1);
    miss = 0;
    if (i >= ix.length) i = 0;
  }
  if (ix.length === 3) out.push(...ix);
  return [p, out];
}
let gl = null, tools = null;
/** One for all the squares: what it draws is copied at once. */
function engine() {
  if (gl && !gl.isContextLost()) return gl;
  gl = canvas(8, 8).getContext("webgl", { antialias: true, alpha: false, preserveDrawingBuffer: true });
  if (!gl) return null;
  const make = (type, text) => { const s = gl.createShader(type); gl.shaderSource(s, text); gl.compileShader(s); return s; }, p = gl.createProgram();
  gl.attachShader(p, make(gl.VERTEX_SHADER, `attribute vec4 at; uniform vec4 turn; uniform vec4 room; varying float light; varying vec2 on;
void main() {
  float x = at.x * turn.x - at.y * turn.y, y = at.x * turn.y + at.y * turn.x, z = at.z - room.z;
  gl_Position = vec4(x * room.x, (z * turn.w + y * turn.z) * room.y, (y * turn.w - z * turn.z) * 0.2, 1.0);
  gl_PointSize = room.w; light = at.w; on = vec2((at.x + 1.0) / 2.0, (1.0 - at.y) / 2.0);
}`));
  gl.attachShader(p, make(gl.FRAGMENT_SHADER, `precision mediump float; uniform sampler2D floor_; uniform float kind; varying float light; varying vec2 on;
void main() {
  if (kind > 1.5) { float d = length(gl_PointCoord - 0.5) * 2.0; if (d > 1.0) discard; }
  gl_FragColor = kind < 0.5 ? texture2D(floor_, on) : vec4(vec3(light), 1.0);
}`));
  gl.linkProgram(p);
  if (!gl.getProgramParameter(p, gl.LINK_STATUS)) return gl = null;
  gl.useProgram(p);
  tools = { at: gl.getAttribLocation(p, "at"), turn: gl.getUniformLocation(p, "turn"), room: gl.getUniformLocation(p, "room"), kind: gl.getUniformLocation(p, "kind") };
  gl.enableVertexAttribArray(tools.at);
  gl.enable(gl.DEPTH_TEST);
  return gl;
}
/** The square, ready to turn. None: this computer cannot draw it. */
function block(data, w, h) {
  if (!engine()) return null;
  const solid = [], light = [], dots = [], small = data.blocks, push = (l, ...all) => { for (const q of all) l.push(...q); };
  const quad = (l, a, b, c, d) => push(l, a, b, c, a, c, d);
  /** A line on the ground or on a roof, as wide as it is asked. */
  const line = (a, b, z, w, k) => { const d = [b[0] - a[0], b[1] - a[1]], n = Math.max(1e-9, Math.hypot(...d)), u = [d[0] / n * w, d[1] / n * w], s = [u[1], -u[0]]; quad(light, [a[0] - s[0] - u[0], a[1] - s[1] - u[1], z, k], [a[0] + s[0] - u[0], a[1] + s[1] - u[1], z, k], [b[0] + s[0] + u[0], b[1] + s[1] + u[1], z, k], [b[0] - s[0] + u[0], b[1] - s[1] + u[1], z, k]); };
  const post = (a, low, high, w, k) => { for (const [x, y] of [[w, 0], [0, w]]) quad(light, [a[0] - x, a[1] - y, low, k], [a[0] + x, a[1] + y, low, k], [a[0] + x, a[1] + y, high, k], [a[0] - x, a[1] - y, high, k]); };
  const rim = [[1, -1, -90], [1, 1, 0], [-1, 1, 90], [-1, -1, 180]].flatMap(([x, y, a]) => Array.from({ length: 17 }, (_, i) => { const t = (a + i / 16 * 90) * RAD; return [x * (1 - ROUND) + Math.cos(t) * ROUND, y * (1 - ROUND) + Math.sin(t) * ROUND]; }));
  const sides = r => r.map((a, i) => [a, r[(i + 1) % r.length]]), floor = [];
  for (const [a, b] of sides(rim)) {
    push(floor, [0, 0, 0, 0], [...a, 0, 0], [...b, 0, 0]);
    quad(solid, [...a, 0, 0], [...b, 0, 0], [...b, DEEP, 0], [...a, DEEP, 0]);
    line(a, b, 0.0015, 0.0045, 0.4);
    line(a.map(x => x * 1.004), b.map(x => x * 1.004), DEEP, 0.0045, 0.4);
  }
  for (const s of data.solids) {
    const [p, t] = triangles(s.rings);
    for (const i of t) solid.push(...p[i], s.high, small ? 0.055 : 0.122);
    s.rings.forEach((r, n) => {
      const way = (n ? -1 : 1) * (area(r) < 0 ? -1 : 1);
      for (const [a, b] of sides(r)) {
        const d = [b[0] - a[0], b[1] - a[1]], l = Math.hypot(...d);
        if (l < 1e-7) continue;
        const x = d[1] / l * way, y = -d[0] / l * way, k = small ? 0.1 + 0.075 * (0.8 * x - 0.6 * y) : 0.05 + 0.05 * Math.max(0, -x);
        quad(solid, [...a, s.low, k], [...b, s.low, k], [...b, s.high, k], [...a, s.high, k]);
        if (small) line(a, b, s.high + 0.002, 0.0065, 0.72); else { line(a, b, s.high + 0.0015, 0.0026, 0.5); post(a, s.low, s.high, 0.0015, 0.28); }
      }
    });
    if (!small) continue;
    // dots at the same distance on all of the roofs
    const gap = 0.066, xs = s.rings[0].map(p => p[0]), ys = s.rings[0].map(p => p[1]);
    for (let j = Math.ceil(Math.min(...ys) / gap); j * gap <= Math.max(...ys); j++) for (let i = Math.ceil(Math.min(...xs) / gap); i * gap <= Math.max(...xs); i++) { const q = [i * gap, j * gap]; if (within(s.rings[0], q) && !s.rings.slice(1).some(r => within(r, q))) dots.push(...q, s.high + 0.004, 0.75); }
  }
  for (const e of data.edges) for (const [a, b] of sides(e)) line(a, b, 0.004, 0.012, 0.97);
  const high = Math.max(0, ...data.solids.map(s => s.high)), on = Math.max(0, ...data.solids.filter(s => within(s.rings[0], [0, 0])).map(s => s.high));
  const reach = (1 - ROUND) * Math.SQRT2 + ROUND, tall = 2 * reach * Math.sin(LEAN) + (high - DEEP) * Math.cos(LEAN), scale = Math.min((w - 16) / (2 * reach), (h - 14) / tall), middle = (high + DEEP) / 2;
  const all = [floor, solid, light, dots].map(l => new Float32Array(l));
  let owner = null, buffers = [], texture = null;
  /** What the graphics card holds. Made again if it was lost. */
  function ready() {
    const g = engine();
    if (!g || owner === g) return g;
    owner = g;
    buffers = all.map(l => { const b = g.createBuffer(); g.bindBuffer(g.ARRAY_BUFFER, b); g.bufferData(g.ARRAY_BUFFER, l, g.STATIC_DRAW); return b; });
    texture = g.createTexture();
    g.bindTexture(g.TEXTURE_2D, texture);
    g.texImage2D(g.TEXTURE_2D, 0, g.RGBA, g.RGBA, g.UNSIGNED_BYTE, data.picture);
    g.generateMipmap(g.TEXTURE_2D);
    g.texParameteri(g.TEXTURE_2D, g.TEXTURE_MIN_FILTER, g.LINEAR_MIPMAP_LINEAR);
    const sharp = g.getExtension("EXT_texture_filter_anisotropic");
    if (sharp) g.texParameteri(g.TEXTURE_2D, sharp.TEXTURE_MAX_ANISOTROPY_EXT, 8);
    return g;
  }
  return {
    outline: data.outline,
    /** The square turned this much, on a sheet of its size. */
    draw(c, k, turn) {
      const g = ready(), W = Math.round(w * k), H = Math.round(h * k);
      if (!g) return;
      if (g.canvas.width !== W || g.canvas.height !== H) { g.canvas.width = W; g.canvas.height = H; }
      g.viewport(0, 0, W, H);
      g.clearColor(0, 0, 0, 1);
      g.clear(g.COLOR_BUFFER_BIT | g.DEPTH_BUFFER_BIT);
      g.uniform4f(tools.turn, Math.cos(turn), Math.sin(turn), Math.sin(LEAN), Math.cos(LEAN));
      g.uniform4f(tools.room, scale / (w / 2), scale / (h / 2), middle, 3 * k);
      g.bindTexture(g.TEXTURE_2D, texture);
      all.forEach((l, i) => {
        if (!l.length) return;
        g.uniform1f(tools.kind, [0, 1, 1, 2][i]);
        g.bindBuffer(g.ARRAY_BUFFER, buffers[i]);
        g.vertexAttribPointer(tools.at, 4, g.FLOAT, false, 0, 0);
        g.drawArrays(i === 3 ? g.POINTS : g.TRIANGLES, 0, l.length / 4);
      });
      const o = c.getContext("2d");
      if (c.width !== W || c.height !== H) { c.width = W; c.height = H; }
      o.setTransform(1, 0, 0, 1, 0, 0);
      o.drawImage(g.canvas, 0, 0);
      if (!data.point) return;
      // over the roof it is under
      o.setTransform(k, 0, 0, k, 0, 0);
      const y = h / 2 - (on + 0.02 - middle) * Math.cos(LEAN) * scale;
      circle(o, w / 2, y, 0.075 * scale); o.fillStyle = "#000"; o.fill();
      circle(o, w / 2, y, 0.048 * scale); o.fillStyle = "#fff"; o.fill();
    },
    forget() { if (owner && owner === gl) { buffers.forEach(b => owner.deleteBuffer(b)); owner.deleteTexture(texture); } owner = null; },
  };
}
return { readLand, start, point, around, shape, trip, FLAT, view, zoomed, over, houses, quarter, block };
})();
