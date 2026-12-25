// The three views of the app, one after the other: how, where and when. Each stays in place while the page scrolls, and
// moves with it. The globe, the streets and the dates are drawn by the same rules as in the app (places.js, streets.js
// and chart.js), from assets/map.json: nothing is asked of another site. Without this script, only the words show.
(() => {
const here = new URL(".", document.currentScript.src).href, lang = document.documentElement.lang;
const calm = matchMedia("(prefers-reduced-motion: reduce)");
const clamp = (x, a = 0, b = 1) => Math.max(a, Math.min(b, x)), mix = (a, b, k) => a + (b - a) * k;
const ease = x => { x = clamp(x); return x * x * (3 - 2 * x); };
/** How far one is between two moments of the scroll, smoothly. */
const part = (p, a, b) => ease((p - a) / (b - a));
const el = (name, cls, ...inside) => { const e = document.createElement(name); if (cls) e.className = cls; e.append(...inside); return e; };
const icon = (d, size = 16) => { const e = el("span"); e.innerHTML = `<svg width="${size}" height="${size}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="${d}"/></svg>`; return e.firstChild; };
/** The icons of the app for a custom card, a place and a text. */
const ICONS = { nodes: "M15 4.500a3 3 0 1 1-6 0 3 3 0 0 1 6 0zM6 12a3 3 0 1 1-6 0 3 3 0 0 1 6 0zM24 12a3 3 0 1 1-6 0 3 3 0 0 1 6 0zM15 19.500a3 3 0 1 1-6 0 3 3 0 0 1 6 0zM9.900 6.600l-4.800 3.300M6 12h12M18.900 14.100l-4.800 3.300", pin: "M12 21c5-5.500 7-8.500 7-11.500a7 7 0 1 0-14 0C5 12.500 7 15.500 12 21zM14.500 9.500a2.500 2.500 0 1 1-5 0 2.500 2.500 0 0 1 5 0z", "doc.text": "M6 3h8l4 4v14H6zM14 3v4h4M9 12h6M9 16h6" };
const font = "-apple-system, BlinkMacSystemFont, 'Segoe UI', system-ui, sans-serif";

// ── How: the graph ──
function graph(stage) {
  const world = stage.querySelector(".world"), cards = [...world.querySelectorAll(".node")], names = [...world.querySelectorAll(".way")];
  const NS = "http://www.w3.org/2000/svg", wires = document.createElementNS(NS, "svg"), make = (name, at) => { const e = document.createElementNS(NS, name); for (const k in at) e.setAttribute(k, at[k]); wires.append(e); return e; };
  world.prepend(wires);
  const ways = names.map((label, i) => {
    const tint = make("linearGradient", { id: "way" + i, gradientUnits: "userSpaceOnUse" });
    tint.innerHTML = '<stop stop-color="#fff" stop-opacity=".17"/><stop offset="1" stop-color="#fff" stop-opacity=".85"/>';
    return { label, tint, line: make("path", { fill: "none", stroke: `url(#way${i})`, "stroke-width": 1.4, pathLength: 1, "stroke-dasharray": "1 1" }), plug: make("path", { stroke: "#fff", "stroke-opacity": .85, "stroke-width": 7, fill: "none" }), run: make("path", { class: "run", fill: "none", stroke: "#fff", "stroke-opacity": .9, "stroke-width": 2.4, "stroke-linecap": "round", "stroke-dasharray": "0.001 16" }),
      from: cards[label.dataset.from], own: label.dataset.from === "0", far: cards[label.dataset.to].classList.contains("file"), to: cards[label.dataset.to] };
  });
  let spots, small, W, H, T;
  // a soft curve between two cards, which leaves and arrives square to their sides (geometry, in the app)
  function curve(a, b) {
    const dx = b.x - a.x, dy = b.y - a.y, len = Math.hypot(dx, dy), ax = dx / len, ay = dy / len, way = t => ({ x: a.x + dx * t, y: a.y + dy * t });
    const outline = (p, r) => {
      const c = Math.min(18, r.w / 2, r.h / 2), x = clamp(p.x, r.x - r.w / 2 + c, r.x + r.w / 2 - c), y = clamp(p.y, r.y - r.h / 2 + c, r.y + r.h / 2 - c), vx = p.x - x, vy = p.y - y, d = Math.hypot(vx, vy);
      return d > .001 ? { x: x + vx / d * c, y: y + vy / d * c, ox: vx / d, oy: vy / d, away: d - c } : { ...p, ox: 0, oy: 0, away: -c };
    };
    const exit = (r, end) => { let low = end, high = 1 - end; for (let i = 0; i < 20; i++) { const t = (low + high) / 2; if (outline(way(t), r).away < 0) low = t; else high = t; } return high; };
    const s = outline(way(exit(a, 0)), a), e = outline(way(exit(b, 1)), b), span = Math.hypot(e.x - s.x, e.y - s.y);
    const r1 = span / 2 * Math.max(.2, s.ox * ax + s.oy * ay), r2 = span / 2 * Math.max(.2, -e.ox * ax - e.oy * ay), plug = [];
    const c = { x: s.x + s.ox * r1, y: s.y + s.oy * r1 }, d = { x: e.x + e.ox * r2, y: e.y + e.oy * r2 };
    for (let i = -4; i <= 4; i++) { const q = outline({ x: e.x - e.oy * 5 * i / 4, y: e.y + e.ox * 5 * i / 4 }, b); plug.push(`${q.x} ${q.y}`); }
    return { d: `M${s.x} ${s.y}C${c.x} ${c.y} ${d.x} ${d.y} ${e.x} ${e.y}`, plug: "M" + plug.join("L"), s, e, mid: [(s.x + 3 * c.x + 3 * d.x + e.x) / 8, (s.y + 3 * c.y + 3 * d.y + e.y) / 8] };
  }
  return {
    size(w, h, top) {
      W = w; H = h; T = top; small = w < 620;
      world.classList.toggle("small", small);
      spots = new Map(cards.map(c => { const [x, y] = (small ? c.dataset.small : c.dataset.at).split(" ").map(Number); c.style.left = x + "px"; c.style.top = y + "px"; return [c, { x, y, w: c.offsetWidth, h: c.offsetHeight }]; }));
      for (const w of ways) {
        const g = curve(spots.get(w.from), spots.get(w.to));
        w.line.setAttribute("d", g.d); w.run.setAttribute("d", g.d); w.plug.setAttribute("d", g.plug);
        // a gradient without width would not be drawn
        for (const [k, v] of Object.entries({ x1: g.s.x, y1: g.s.y, x2: g.e.x + .1, y2: g.e.y + .1 })) w.tint.setAttribute(k, v);
        w.label.style.left = g.mid[0] + "px";
        w.label.style.top = g.mid[1] + "px";
      }
    },
    draw(p) {
      // from the first card to the whole graph
      const wide = small ? 396 : 940, tall = small ? 602 : 516, low = small ? 16 : 31, fit = Math.min((W - 20) / wide, (H - T - (small ? 40 : 56)) / tall, 1.25);
      const back = part(p, .06, .34), k = Math.exp(mix(Math.log(fit * 1.6), Math.log(fit), back));
      world.style.transform = `translate(${W / 2}px, ${(H + T) / 2 - mix(0, low * k, back)}px) scale(${k})`;
      ways.forEach((w, i) => {
        const no = small && w.far, at = no ? 9 : .1 + i * .11, line = part(p, at, at + .15), end = part(p, at + .12, at + .18);
        w.line.setAttribute("stroke-dashoffset", 1 - line);
        w.line.style.opacity = line > 0 ? 1 : 0;
        w.plug.style.opacity = end;
        w.run.style.display = w.own && !no ? "" : "none";
        w.label.style.opacity = part(p, at + .08, at + .17);
        const show = part(p, at + .07, at + .19);
        w.to.style.opacity = show;
        w.to.style.scale = .92 + .08 * show;
      });
      cards[0].classList.toggle("on", p < .1 || p > .9);
      // the first card is selected: light runs along its links
      world.classList.toggle("lit", p > .9);
    },
  };
}

// ── Where: the globe, the map, then the streets ──
function places(stage) {
  const RAD = Math.PI / 180, plane = stage.querySelector("canvas"), g = plane.getContext("2d"), credit = stage.querySelector(".credit");
  const spots = [...stage.querySelectorAll(".spots li")].map(li => ({ name: li.textContent, lon: +li.dataset.lon, lat: +li.dataset.lat }));
  const mercator = lat => Math.log(Math.tan(Math.PI / 4 + clamp(lat, -84.5, 84.5) * RAD / 2)) / RAD;
  const LANDS = [["ES", -3.6, 40.2, 12.6], ["PT", -8, 39.7, 3.3], ["MA", -6.3, 31.9, 12], ["DZ", 2.6, 28, 20], ["FR", 2.5, 46.5, 12.8], ["TN", 9.5, 34, 4], ["IT", 12.4, 42.9, 11], ["GB", -1.6, 52.6, 7], ["DE", 10.3, 51, 9]];
  const called = new Intl.DisplayNames([lang], { type: "region" });
  // kinds, as in the app: areas up to GREEN, then lines. The colour of each, how wide it is at zoom 14, and when it is first seen.
  const WATER = 0, GREEN = 1, VILLAGE = 10;
  const LOOK = { 2: ["#707070", 1, 0], 3: ["#000", 1.6, 10], 4: ["#262626", .7, 14.2], 5: ["#2e2e2e", .8, 11.5], 6: ["#3a3a3a", 1, 11.5], 7: ["#525252", 1.4, 9.5], 8: ["#757575", 1.7, 7], 9: ["#9c9c9c", 2.1, 7], 12: ["#525252", 4, 0], 13: ["#3a3a3a", 1.6, 0], 14: ["#5c5c5c", 1.2, 0] };
  let land, W = 0, H = 0, T = 0, last = 0, asked;

  const walk = (steps, by = 1) => { let x = 0, y = 0; const out = []; for (let i = 0; i < steps.length; i += 2) out.push([(x += steps[i]) / by, (y += steps[i + 1]) / by]); return out; };
  function prepared(points, drawn) {
    const n = points.length, r = { n, lon: new Float32Array(n), my: new Float32Array(n), x: new Float32Array(n), y: new Float32Array(n), z: new Float32Array(n), seam: new Uint8Array(n), west: 180, east: -180 };
    points.forEach(([lon, lat], i) => {
      const c = Math.cos(lat * RAD), was = points[i - 1];
      r.lon[i] = lon; r.my[i] = mercator(lat);
      r.x[i] = c * Math.cos(lon * RAD); r.y[i] = c * Math.sin(lon * RAD); r.z[i] = Math.sin(lat * RAD);
      // not drawn: the edges of the sheet the world was cut on, and a border its other country draws
      const line = drawn && i ? [was, points[i]].map(String).sort().join(" ") : "";
      r.seam[i] = i && (drawn?.has(line) || Math.abs(lon) > 179.98 && Math.abs(was[0]) > 179.98 || lat < -89 || was[1] < -89) ? 1 : 0;
      if (line) drawn.add(line);
      r.west = Math.min(r.west, lon); r.east = Math.max(r.east, lon);
    });
    return r;
  }
  function paths(kinds) {
    return kinds.map(([kind, lines]) => {
      const path = new Path2D();
      for (const l of lines) { walk(l).forEach(([x, y], i) => i ? path.lineTo(x, y) : path.moveTo(x, y)); if (kind <= GREEN) path.closePath(); }
      return [kind, path];
    });
  }
  async function read() {
    const all = await (await fetch(here + "assets/map.json?v=1")).json(), drawn = new Set();
    const houses = all.houses.map(([z, x, y, lines, list]) => {
      const floor = new Path2D(), rows = list.map(([height, base, rings]) => {
        const h = { height, base, rings: rings.map(r => walk(r)), x0: 1e9, x1: -1e9, y0: 1e9, y1: -1e9 };
        for (const r of h.rings) {
          r.forEach(([a, b], i) => { h.x0 = Math.min(h.x0, a); h.x1 = Math.max(h.x1, a); h.y0 = Math.min(h.y0, b); h.y1 = Math.max(h.y1, b); if (i) floor.lineTo(a, b); else floor.moveTo(a, b); });
          floor.closePath();
          r.push(r[0]);
        }
        return h;
      });
      // from north to south: what is nearer hides what is behind
      return { z, x, y, paths: paths(lines), floor, rows: rows.sort((a, b) => a.y1 - b.y1) };
    });
    land = { at: all.at, rings: all.rings.map(r => prepared(walk(r, 100), drawn)), dots: prepared(walk(all.dots, 100)), cities: all.cities.map(c => ({ lon: c[0], lat: c[1], name: c[3][lang.split("-")[0]] ?? c[2] })),
      streets: all.streets.map(([z, x, y, lines, labels, towns]) => ({ z, x, y, paths: paths(lines), labels, towns })), houses };
    if (W) draw(last);
  }

  /** The land in dots, as on the globe: on squares of the world, with those between them as one comes closer. */
  function dots(k, x, y, world, left, top, right, low, light) {
    const deep = Math.log2(world / (15 * k)), wide = world / 2 ** Math.floor(deep), side = 1.9 * k, more = deep - Math.floor(deep);
    for (const [half, alpha] of [[0, 1], [1, more]]) {
      if (alpha < .05) continue;
      const step = half ? wide / 2 : wide;
      g.beginPath();
      for (let j = Math.ceil((top - side - y) / step); y + j * step < low + side; j++) for (let i = Math.ceil((left - side - x) / step); x + i * step < right + side; i++)
        if (!half || i & 1 || j & 1) g.rect(x + i * step - side / 2, y + j * step - side / 2, side, side);
      g.fillStyle = `rgba(255, 255, 255, ${.22 * alpha * light})`;
      g.fill();
    }
  }
  function lines(p, zoom, k, by) {
    for (const [kind, path] of p.paths) {
      if (kind <= GREEN || !LOOK[kind]) continue;
      const [colour, wide, from] = LOOK[kind];
      if (zoom < from) continue;
      g.strokeStyle = colour;
      g.lineWidth = Math.max(.6, wide * 1.55 ** (zoom - 14)) * k / by;
      g.stroke(path);
    }
  }
  function streets(v, k, light, rise) {
    const zoom = v.zoom, shown = [], cx = (v.lon + 180) / 360, cy = (180 - v.north) / 360;
    const tile = p => {
      const n = 2 ** p.z, size = v.world / n, left = Math.round((v.x + (p.x - cx * n) * size) * k), top = Math.round((v.y + (p.y - cy * n) * size) * k), wide = Math.round((v.x + (p.x + 1 - cx * n) * size) * k) - left, high = Math.round((v.y + (p.y + 1 - cy * n) * size) * k) - top;
      return left > W * k || top > H * k || left + wide < 0 || top + high < -200 ? null : { left, top, wide, high, by: wide / 4096 };
    };
    for (const [z, from] of [[10, 9.4], [12, 11.4], [14, 13.4]]) {
      // the next level comes over the one before, which goes once it is covered
      const alpha = z === 10 ? light : clamp((zoom - from) / .5);
      if (!alpha || z < 14 && zoom > from + 2.6) continue;
      for (const p of land.streets) {
        const t = p.z === z && tile(p);
        if (!t) continue;
        g.save();
        g.globalAlpha = alpha;
        g.setTransform(1, 0, 0, 1, 0, 0);
        g.beginPath(); g.rect(t.left, t.top, t.wide, t.high); g.clip();
        g.fillStyle = "#000"; g.fillRect(t.left, t.top, t.wide, t.high);
        dots(k, t.left, t.top, v.world * k, Math.max(0, t.left), Math.max(0, t.top), Math.min(W * k, t.left + t.wide), Math.min(H * k, t.top + t.high), 1);
        g.setTransform(t.by, 0, 0, t.by, t.left, t.top);
        g.lineJoin = "round";
        for (const [kind, path] of p.paths) {
          if (kind > GREEN) continue;
          if (kind === WATER) { g.strokeStyle = "#5c5c5c"; g.lineWidth = 1.6 * k / t.by; g.stroke(path); }
          g.fillStyle = kind === WATER ? "#000" : "rgba(255, 255, 255, 0.045)";
          g.fill(path);
        }
        lines(p, zoom, k, t.by);
        g.restore();
        if (alpha > .9 && zoom < from + 2) shown.push([p, t.left / k, t.top / k, t.by / k]);
        else if (z === 14 && alpha > .9) shown.push([p, t.left / k, t.top / k, t.by / k]);
      }
    }
    const near = clamp((zoom - 14) / .6);
    if (near) {
      const up = v.world / (40075017 * Math.cos(v.lat * RAD)) * .8 * k * rise;
      for (const p of land.houses) {
        const t = tile(p);
        if (!t) continue;
        g.save();
        g.globalAlpha = near;
        g.lineJoin = "round";
        g.setTransform(t.by, 0, 0, t.by, t.left, t.top);
        lines(p, zoom, k, t.by);
        if (rise < .01) {
          g.fillStyle = "#0b0b0b"; g.fill(p.floor);
          g.strokeStyle = "#484848"; g.lineWidth = .8 * k / t.by; g.stroke(p.floor);
        } else {
          g.setTransform(1, 0, 0, 1, 0, 0);
          g.lineWidth = .8 * k;
          for (const h of p.rows) {
            const rises = h.height * up, foot = h.base * up;
            if (t.left + h.x1 * t.by < 0 || t.left + h.x0 * t.by > W * k || t.top + h.y1 * t.by < 0 || t.top + h.y0 * t.by - rises > H * k) continue;
            const west = new Path2D(), east = new Path2D(), roof = new Path2D(), rim = new Path2D(), seam = new Path2D(), cut = (p, q) => p <= 0 && q <= 0 || p >= 4096 && q >= 4096;
            for (const r of h.rings) for (let i = 0; i < r.length - 1; i++) {
              const a = t.left + r[i][0] * t.by, b = t.top + r[i][1] * t.by, c = t.left + r[i + 1][0] * t.by, d = t.top + r[i + 1][1] * t.by;
              if (i) roof.lineTo(a, b - rises); else roof.moveTo(a, b - rises);
              if (i === r.length - 2) roof.closePath();
              // a building goes on in the next tile: no line where it is cut
              if (!cut(r[i][0], r[i + 1][0]) && !cut(r[i][1], r[i + 1][1])) { rim.moveTo(a, b - rises); rim.lineTo(c, d - rises); }
              else { seam.moveTo(a, b - rises); seam.lineTo(c, d - rises); continue; }
              // the walls that look south: the others are behind
              if (c >= a) continue;
              const w = d < b ? west : east;
              w.moveTo(a, b - foot); w.lineTo(c, d - foot); w.lineTo(c, d - rises); w.lineTo(a, b - rises); w.closePath();
            }
            g.fillStyle = "#161616"; g.fill(west);
            g.fillStyle = "#050505"; g.fill(east);
            g.fillStyle = "#1f1f1f"; g.fill(roof);
            g.strokeStyle = "#1f1f1f"; g.stroke(seam);
            g.strokeStyle = rise < 1 ? `rgb(${Array(3).fill(Math.round(mix(72, 102, rise)))})` : "#666"; g.stroke(rim);
          }
        }
        g.restore();
      }
    }
    return shown;
  }

  /** `p`: from the globe, at 0, to a street, at 1. */
  function draw(p) {
    last = p;
    if (!land || !W) return;
    const k = Math.min(2, devicePixelRatio || 1), [lon1, lat1] = land.at, small = W < 620;
    // the globe turns first; the place is at the centre before one comes close
    const turned = part(p, 0, .34), lon = mix(-62, lon1, turned), lat = mix(24, lat1, turned), y = H / 2 + T * .35, x = W / 2;
    const base = Math.max(60, Math.min(W * .44, H * .42)), last_ = 2 ** (small ? 16 : 16.5) * 512 / 360 / Math.cos(lat1 * RAD) / RAD / base;
    const near = Math.exp(Math.log(last_) * clamp(part(p, .2, .84) * .92 + .08 * clamp((p - .2) / .64)));
    const start = Math.max(2.4, 1.12 * Math.hypot(W / 2, y) / base), u = clamp(Math.log(near / start) / Math.log(1.9)), t = u * u * (3 - 2 * u), r = base * near, degree = r * RAD, squeeze = Math.cos(lat * RAD), north = mercator(lat), world = degree * squeeze * 360;
    const v = { x, y, lon, lat, north, world, zoom: Math.log2(world / 512) }, light = clamp((v.zoom - 9.4) / .6);
    const [a, b, c, d] = [Math.sin(lon * RAD), Math.cos(lon * RAD), Math.sin(lat * RAD), Math.cos(lat * RAD)], s = degree * d, out = [0, 0, 0];
    // a point of the globe, which slides to its place on the map; behind the horizon, it goes away from the centre
    const at = (px, py, pz, east, my) => {
      const q = b * px + a * py, front = c * pz + d * q;
      let sx = b * py - a * px, sy = d * pz - c * q;
      if (t > 0 && front < 0) { const far = (1 - front) / Math.max(.02, Math.hypot(sx, sy)); sx *= far; sy *= far; }
      sx = x + sx * r; sy = y - sy * r;
      if (t > 0) { sx += (x + east * s - sx) * t; sy += (y - (my - north) * s - sy) * t; }
      out[0] = sx; out[1] = sy; out[2] = front;
      return out;
    };
    const eastOf = l => ((l - lon + 540) % 360 + 360) % 360 - 180, pointAt = (l, m) => { const q = Math.cos(m * RAD); return [...at(q * Math.cos(l * RAD), q * Math.sin(l * RAD), Math.sin(m * RAD), eastOf(l), mercator(m))]; };
    const seen = (px, py) => px > -20 && px < W + 20 && py > -20 && py < H + 20;
    g.setTransform(k, 0, 0, k, 0, 0);
    g.clearRect(0, 0, W, H);
    if (light < 1) {
      const shape = new Path2D(), coast = new Path2D(), half = t === 1 ? W / 2 / s : 180;
      for (const ring of land.rings) {
        if (t === 0) {
          let on = false;
          for (let i = 0; i < ring.n; i++) {
            const q = at(ring.x[i], ring.y[i], ring.z[i], 0, 0);
            if (q[2] <= 0) { on = false; continue; }
            if (on && !ring.seam[i]) coast.lineTo(q[0], q[1]); else coast.moveTo(q[0], q[1]);
            on = true;
          }
          continue;
        }
        const off = -lon;
        if (ring.east + off < -half || ring.west + off > half) continue;
        for (let i = 0, was = 0; i < ring.n; i++) {
          const east = ring.lon[i] + off, q = at(ring.x[i], ring.y[i], ring.z[i], clamp(east, -180, 180), ring.my[i]);
          if (i) shape.lineTo(q[0], q[1]); else shape.moveTo(q[0], q[1]);
          // two points out of the same side: nothing to draw between them
          const out_ = (q[0] < 0 ? 1 : q[0] > W ? 2 : 0) | (q[1] < 0 ? 4 : q[1] > H ? 8 : 0), away = out_ & was;
          was = out_;
          if (i && !ring.seam[i] && !away && Math.abs(east) < 180) coast.lineTo(q[0], q[1]); else coast.moveTo(q[0], q[1]);
        }
        shape.closePath();
      }
      if (t > .7) {
        g.save(); g.clip(shape); g.setTransform(1, 0, 0, 1, 0, 0);
        dots(k, x * k - (lon + 180) / 360 * world * k, y * k - (180 - north) / 360 * world * k, world * k, 0, 0, W * k, H * k, ((t - .7) / .3) ** 2);
        g.restore();
      }
      g.strokeStyle = `rgba(255, 255, 255, ${.2 + .08 * t})`;
      g.lineWidth = .8;
      g.lineJoin = "round";
      g.stroke(coast);
      if (t < 1) {
        const l = land.dots, size = Math.min(1.5, Math.sqrt(near)) * 1.6;
        g.fillStyle = "#fff";
        for (let i = 0; i < l.n; i++) {
          const q = at(l.x[i], l.y[i], l.z[i], eastOf(l.lon[i]), l.my[i]);
          if (q[2] < .03 || !seen(q[0], q[1])) continue;
          g.globalAlpha = (.1 + .24 * q[2]) * (1 - t);
          g.fillRect(q[0] - size / 2, q[1] - size / 2, size, size);
        }
        g.globalAlpha = 1;
      }
      if (t < 1) { g.beginPath(); g.arc(x, y, r, 0, 7); g.strokeStyle = `rgba(255, 255, 255, ${.5 * (1 - t)})`; g.lineWidth = 1; g.stroke(); }
    }
    const rise = part(p, .84, .96), shown = light ? streets(v, k, light, rise) : [];

    // a name is written only where nothing is under it
    const taken = [[0, 0, W, T]], take = q => taken.push(q), free = (px, py, w) => !taken.some(q => px < q[2] && px + w > q[0] && py - 7 < q[3] && py + 7 > q[1]);
    const write = (text, px, py, w, colour) => { take([px - 4, py - 9, px + w + 4, py + 9]); g.lineWidth = 4; g.strokeStyle = "#000"; g.strokeText(text, px, py); g.fillStyle = colour; g.fillText(text, px, py); };
    g.textBaseline = "middle"; g.textAlign = "left"; g.lineJoin = "round";
    const main = spots[0], marks = spots.map(q => [q, ...pointAt(q.lon, q.lat)]).filter(([, px, py, front]) => (t === 1 || front > .02) && seen(px, py));
    for (const [q, px, py] of marks) {
      const size = q === main ? 6 : 5;
      g.beginPath(); g.arc(px, py, size + 3, 0, 7); g.fillStyle = "#000"; g.fill();
      g.beginPath(); g.arc(px, py, size, 0, 7); g.fillStyle = q === main ? "#f5f6f8" : "#9aa1ac"; g.fill();
      take([px - 7, py - 7, px + 7, py + 7]);
    }
    g.font = `500 11.5px ${font}`;
    for (const [q, px, py] of marks) {
      const w = g.measureText(q.name).width, spot = [[px + 13, py], [px - w - 13, py], [px - w / 2, py + 18], [px - w / 2, py - 18]].find(([m, n]) => free(m, n, w) && m > 6 && m + w < W - 4);
      if (spot) write(q.name, ...spot, w, q === main ? "#f5f6f8" : "#c9ccd2");
    }
    if (t > .4) {
      g.globalAlpha = (t - .4) / .6;
      const cities = list => {
        if (degree <= 28 || v.zoom > 11.5) return;
        g.font = `11px ${font}`;
        for (const q of list) {
          const [px, py] = pointAt(q.lon, q.lat), w = g.measureText(q.name).width;
          if (!seen(px, py) || !free(px - 3, py, w + 12)) continue;
          g.fillStyle = "#8e939c"; g.fillRect(px - 1.5, py - 1.5, 3, 3);
          write(q.name, px + 7, py, w, "#a5a9b1");
        }
      };
      cities(land.cities.slice(0, 12));
      if (degree < 160) {
        g.font = `500 11px ${font}`;
        for (const [code, l, m, wide] of LANDS) {
          const name = called.of(code), [px, py, front] = pointAt(l, m), w = g.measureText(name).width;
          if (front > 0 && seen(px, py) && wide * s > w * 1.1 && free(px - w / 2, py, w)) write(name, px - w / 2, py, w, "#8e939c");
        }
      }
      cities(land.cities.slice(12));
      names(shown, v.zoom, { free, take, write });
      g.globalAlpha = 1;
    }
    credit.style.opacity = light;
  }
  /** The names of the districts, then of the streets. */
  function names(shown, zoom, { free, take, write }) {
    const known = new Set(), inside = (x, y) => x > 0 && x < W && y > 0 && y < H;
    g.font = `500 11px ${font}`;
    if (zoom > 11) for (const [p, left, top, by] of shown) for (const [kind, name, nx, ny] of p.towns) {
      const x = left + nx * by, y = top + ny * by, w = g.measureText(name).width;
      if (kind > VILLAGE && zoom < 13 || !inside(x, y) || known.has(name) || !free(x - w / 2, y, w)) continue;
      known.add(name);
      write(name, x - w / 2, y, w, kind > VILLAGE ? "#7f848d" : "#a5a9b1");
    }
    g.font = `10.5px ${font}`;
    const near = new Map();
    for (const [p, left, top, by] of shown) for (const [kind, name, nx, ny, angle, long] of p.labels) {
      if (long * by < 30 || !LOOK[kind] || LOOK[kind][2] > zoom) continue;
      const x = left + nx * by, y = top + ny * by;
      if (!inside(x, y)) continue;
      const w = g.measureText(name).width, others = near.get(name) ?? [];
      if (long * by < w + 8 || others.some(o => Math.hypot(o[0] - x, o[1] - y) < 260)) continue;
      const cos = Math.cos(angle), sin = Math.sin(angle), n = Math.ceil(w / 12), on = Array.from({ length: n + 1 }, (_, i) => (i / n - .5) * w).map(q => [x + q * cos, y + q * sin]);
      if (!on.every(([m, o]) => free(m - 5, o, 10))) continue;
      on.forEach(([m, o]) => take([m - 7, o - 7, m + 7, o + 7]));
      near.set(name, [...others, [x, y]]);
      g.save();
      g.translate(x, y); g.rotate(angle);
      g.lineWidth = 3; g.strokeStyle = "#000"; g.strokeText(name, -w / 2, 0);
      g.fillStyle = "#8e939c"; g.fillText(name, -w / 2, 0);
      g.restore();
    }
  }
  return {
    draw,
    size(w, h, top) { W = w; H = h; T = top; const s = Math.min(2, devicePixelRatio || 1); plane.width = Math.round(w * s); plane.height = Math.round(h * s); },
    // the map is only read when one comes near it
    near() { asked ??= read().catch(() => { asked = null; }); },
  };
}

// ── When: the dates ──
function dates(stage) {
  const DAY = 86400, YEAR = 365.25 * DAY, CARD = 40, CLOSE = 26;
  const plot = stage.querySelector(".plot"), axis = stage.querySelector(".axis"), list = stage.querySelector(".moments"), many = stage.dataset.dates;
  const say = (t, how) => new Intl.DateTimeFormat(lang, { calendar: "gregory", timeZone: "UTC", ...how }).format(new Date(t * 1000));
  const all = [...list.children].map(row => ({ row, t: Date.parse(row.dataset.t) / 1000 + DAY / 2, name: row.textContent.trim(), icon: row.dataset.icon }));
  const pen = document.createElement("canvas").getContext("2d"), widths = new Map();
  const widthOf = (text, bold) => { const k = bold + text; if (!widths.has(k)) { pen.font = `${bold ? 600 : 400} 12.5px ${font}`; widths.set(k, Math.ceil(pen.measureText(text).width) + 1); } return widths.get(k); };
  const first = all[0].t, end = all.at(-1).t, crowd = all.filter(d => new Date(d.t * 1000).getUTCFullYear() === +(stage.dataset.year ?? 1872));
  const WHOLE = [first - (end - first) * .08, end + (end - first) * .08], CLOSER = [crowd[0].t - 6 * DAY, crowd.at(-1).t + 9 * DAY];
  // the marks of the axis: the closest that are not too close, a step of years, months or days
  const STEPS = [["y", 10], ["y", 5], ["y", 2], ["y", 1], ["m", 6], ["m", 3], ["m", 1], ["d", 14], ["d", 7], ["d", 2], ["d", 1]], LASTS = { y: YEAR, m: YEAR / 12, d: DAY };
  function marks([a, b], width) {
    const [u, n] = STEPS.filter(([u, n]) => n * LASTS[u] * width / (b - a) >= 46).at(-1) ?? STEPS[0], out = [], at = (y, m = 0, d = 1) => Date.UTC(y, m, d) / 1000, from = new Date(a * 1000), y0 = from.getUTCFullYear();
    if (u === "y") for (let y = Math.floor(y0 / n) * n; at(y) <= b; y += n) out.push(at(y));
    else if (u === "m") for (let m = 0; at(y0, m) <= b; m += n) out.push(at(y0, m));
    else for (let m = from.getUTCMonth(); at(y0, m) <= b; m++) for (let d = 1; n > 1 ? d + n / 2 <= 30 : d <= new Date(at(y0, m + 1) * 1000 - 1).getUTCDate(); d += n) out.push(at(y0, m, d));
    return out.filter(t => t >= a && t <= b).map(t => {
      const d = new Date(t * 1000), year = d.getUTCMonth() === 0 && d.getUTCDate() === 1, big = u === "y" || u === "m" && year;
      return { t, big, text: say(t, big ? { year: "numeric" } : u === "m" ? { month: "short" } : { day: "numeric", month: "short" }) };
    });
  }
  const kept = new Map();
  /** An element that stays from one drawing to the next, so that it can move and fade. */
  function keep(key, make, parent) { let e = kept.get(key); if (!e) { kept.set(key, e = make()); parent.append(e); } e.used = true; return e; }
  const field = el("div", "field");
  plot.append(field);
  let W = 0, line_ = 57;
  return {
    size() {
      W = plot.clientWidth;
      // no room for the year on a phone, beside the bar of the small Hush
      for (const d of all) d.about = say(d.t, W < 280 ? { day: "numeric", month: "short" } : { day: "numeric", month: "long", year: "numeric" });
      line_ = clamp((plot.clientHeight - 16) / 5, 48, 96); for (const e of kept.values()) e.remove(); kept.clear(); },
    /** `read`: whether one of them is lit, as when one goes through them. */
    draw(p, read = true) {
      if (!W) return;
      // each step is as much closer as the one before
      const k = part(p, .14, .68), wide = Math.exp(mix(Math.log(WHOLE[1] - WHOLE[0]), Math.log(CLOSER[1] - CLOSER[0]), k)), done = (WHOLE[1] - WHOLE[0] - wide) / (WHOLE[1] - WHOLE[0] - CLOSER[1] + CLOSER[0]);
      const a = mix(WHOLE[0], CLOSER[0], done), span = [a, a + wide], x = t => (t - a) / wide * W;
      // the one that is read, once they have come apart
      const now = !read || p < .7 ? null : crowd[Math.min(crowd.length - 1, Math.floor((p - .7) / .28 * crowd.length))];
      for (const e of kept.values()) e.used = false;
      const cards = [];
      for (const d of all) {
        const at = x(d.t), was = cards.at(-1);
        if (at < -60 || at > W + 60) continue;
        if (was && at - was.p < CLOSE) was.dates.push(d); else cards.push({ p: at, dates: [d] });
      }
      // one below the other, in the middle of the screen
      const above = Math.max(8, (plot.clientHeight - cards.length * line_) / 2);
      for (const [line, c] of cards.entries()) {
        const several = c.dates.length > 1, d = c.dates[0], name = several ? `${c.dates.length.toLocaleString(lang)} ${many}` : d.name, about = several ? say(d.t, { year: "numeric" }) : d.about;
        const icons = [...new Set(c.dates.map(d => d.icon))].slice(0, 3), label = icons.length * 21 + Math.min(widthOf(name, true), W < 280 ? W - 130 : W - 200, 210) + 20, w = label + 8 + widthOf(about, false) + 22;
        c.x = c.p + w > W - 6 ? Math.max(4, c.p - w) : c.p;
        const y = above + line * line_, key = c.dates.map(d => all.indexOf(d)).join(), b = keep(key, () => el("div", "event", el("span", "label", ...icons.map(i => icon(ICONS[i], 15)), el("b", "", name)), el("small", "", about)), field), dot = keep("dot" + key, () => el("s"), field);
        const faint = clamp((c.p + 60) / 60) * clamp((W + 60 - c.p) / 60);
        b.firstChild.style.width = label + "px";
        // it changes line, or side, smoothly
        b.style.cssText = `width:${w}px;top:${y}px;margin-left:${c.x - c.p}px;translate:${c.p}px 0;opacity:${faint}`;
        b.classList.toggle("on", !!now && c.dates.includes(now));
        dot.style.cssText = `top:${y + CARD + 4}px;translate:${clamp(c.p, 4, W - 4) - 3.5}px 0;opacity:${faint}`;
      }
      const ticks = marks(span, W), put = [], named = new Set();
      for (const big of [true, false]) for (const m of ticks) if (m.big === big && x(m.t) > 24 && x(m.t) < W - 24 && put.every(q => Math.abs(q - x(m.t)) >= (big ? 48 : 72))) { put.push(x(m.t)); named.add(m); }
      const lit = now && ticks.length ? ticks.reduce((m, n) => Math.abs(n.t - now.t) < Math.abs(m.t - now.t) ? n : m) : null;
      for (const m of ticks) {
        keep("line" + m.t, () => el("i"), field).style.cssText = `translate:${x(m.t)}px 0;opacity:${m.big ? 1 : .5}`;
        const e = keep("mark" + m.t, () => el("span", "", el("i"), el("em")), axis);
        e.style.translate = `${x(m.t)}px 0`;
        e.className = (m.big ? "big" : "") + (m === lit ? " lit" : "");
        e.lastChild.textContent = named.has(m) ? m.text : "";
      }
      for (const [key, e] of kept) if (!e.used) { e.remove(); kept.delete(key); }
    },
  };
}

// ── The small Hush to try: the same two pages, without the scroll ──
const opened = {};
function open(name) {
  const box = document.getElementById("v-" + name), v = opened[name] ??= (name === "map" ? places : dates)(box);
  const { clientWidth, clientHeight } = box.querySelector("canvas") ?? box;
  v.size(clientWidth, clientHeight, 0);
  v.near?.();
  v.draw(name === "map" ? 0 : 1, false);
}
window.hushPage = open;
addEventListener("resize", () => { for (const name in opened) if (!document.getElementById("v-" + name).hidden) open(name); });

// ── The page ──
const MAKE = { graph, map: places, time: dates };
const acts = [...document.querySelectorAll(".scene")].map(act => {
  const win = act.querySelector(".win"), stage = win.querySelector(".stage");
  win.hidden = false;
  return { act, win, stage, pin: act.querySelector(".pin"), say: act.querySelector(".say"), view: MAKE[act.dataset.view](stage), at: null, w: 0, h: 0 };
});
/** Each view takes the whole screen; `top` is where the words end. On a large screen, the cards grow with it. */
function measure(a) {
  const w = a.win.clientWidth, h = a.win.clientHeight, top = a.say.offsetTop + a.say.offsetHeight, k = a.act.dataset.view === "map" ? 1 : clamp(Math.min(w / 1200, h / 780), 1, 1.6);
  if (!w || w === a.w && h === a.h && top === a.top) return;
  a.w = w; a.h = h; a.top = top; a.at = null;
  a.win.style.setProperty("--k", k);
  a.stage.style.width = w / k + "px";
  a.stage.style.height = h / k + "px";
  a.stage.style.setProperty("--top", top / k + "px");
  a.view.size(w / k, h / k, top / k);
}
let running = false, before = 0;
function step(now) {
  const passed = Math.min(64, now - before), high = innerHeight;
  let more = false;
  before = now;
  for (const a of acts) {
    const r = a.act.getBoundingClientRect();
    if (r.top < high * 2 && r.bottom > -high) a.view.near?.();
    if (r.top > high || r.bottom < 0) { a.shown = false; continue; }
    measure(a);
    const long = r.height - a.pin.offsetHeight, to = calm.matches ? 1 : clamp(-r.top / Math.max(1, long));
    // it follows the scroll with a little delay, so that a wheel does not make it jump
    const next = a.at == null || calm.matches || !a.shown ? to : a.at + (to - a.at) * (1 - Math.exp(-passed / 110)), same = Math.abs(next - to) < .0004, at = same ? to : next;
    a.shown = true;
    if (at !== a.at) { a.at = at; a.view.draw(at); }
    if (!same) more = true;
    // it comes from a little further, and goes back as the next one arrives
    const come = calm.matches ? 1 : ease(1 - (r.top - high * .12) / (high * .75)), go = calm.matches ? 0 : ease(1 - (r.bottom - high * .1) / (high * .8));
    a.win.style.opacity = Math.min(come, 1 - go * .75);
    a.win.style.scale = 1.06 - .06 * come + .05 * go;
    a.say.style.opacity = come * (1 - go);
    a.say.style.translate = `0 ${(1 - come) * 36 - go * 24}px`;
  }
  if (more) requestAnimationFrame(step); else running = false;
}
const wake = () => { if (!running) { running = true; before = performance.now(); requestAnimationFrame(step); } };
addEventListener("scroll", wake, { passive: true });
addEventListener("resize", wake);
calm.addEventListener("change", wake);
new ResizeObserver(wake).observe(document.body);
wake();
})();
