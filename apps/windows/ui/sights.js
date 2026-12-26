// What the cards can show on a map: places, IP addresses and trips. A small map at the top of the details of a card, and
// the same one in a large window (Sights.swift, SightPreview.swift, SightWindow.swift and TripViews.swift, on the Mac).
// Reading them asks nothing of anyone.

const SQUARE = ["address", "coordinates", "quarter", "district"], SHAPE = ["region", "country", "continent", "zone", "department"];
const isShape = s => SHAPE.includes(s.kind) || s.kind === "postal" && !!s.key, isSquare = s => SQUARE.includes(s.kind);
const calmly = matchMedia("(prefers-reduced-motion: reduce)");

// ── IP addresses ──
const knownIPs = new Map();
/** What this device says of an address, once it was asked. Null: it is not one. */
const ipOf = text => knownIPs.get(text.trim()) ?? null;
async function lookIPs(list) {
  const all = [...new Set(list.map(t => t.trim()))].filter(t => !knownIPs.has(t));
  if (!all.length) return;
  const found = await invoke("ips", { ips: all }).catch(() => []);
  all.forEach((t, n) => knownIPs.set(t, found[n] ?? null));
}
const countryName = code => { try { return new Intl.DisplayNames([lang], { type: "region" }).of(code); } catch { return code; } };
/** The details it gives to the card of an address, by their usual names. */
function ipDetails(ip) {
  const a = ipOf(ip), p = a?.found?.place, n = a?.found?.network;
  return a?.kind !== "public" ? [] : [["Ville", p?.city], ["Région", p?.region], ["Pays", p && countryName(p.country)], ["Opérateur", n?.name], ["ASN", n && "AS" + n.asn]].filter(([, v]) => v).map(([name, value]) => ({ name, value }));
}

// ── What the cards name ──
const readCards = new Map();
let toRead = new Map(), asking_ = null;
const sightsCame = new Set();
/** The places of a card as it is written there; undefined while it is read. */
function sightsIn(card) {
  const k = JSON.stringify([lang, card]);
  if (readCards.has(k)) return readCards.get(k);
  toRead.set(k, card);
  asking_ ??= (async () => {
    await null;
    while (toRead.size) {
      const all = [...toRead];
      toRead = new Map();
      const list = await invoke("sights", { lang, cards: all.map(([, c], n) => ({ id: String(n), ...c })) }).catch(() => []);
      await lookIPs(list.filter(s => s.kind === "ip").map(s => s.value));
      if (readCards.size > 3000) readCards.clear();
      all.forEach(([k], n) => {
        const mine = list.filter(s => s.card === String(n));
        // the title that only says what a detail says
        readCards.set(k, mine.filter(s => s.field != null || !mine.some(o => o.field != null && o.kind === s.kind && o.title === s.title)));
      });
    }
    asking_ = null;
    for (const f of [...sightsCame]) f();
  })();
}
/** A value that is masked or hidden says nothing, not even to place another one. */
function sightsOf(i) {
  if (i?.kind !== "entity") return [];
  const faces = tree.faces.get(i.uuid) ?? {};
  return sightsIn({ kind: i.entity_type ?? "", title: i.title, fields: (i.fields ?? []).filter(f => !faces[f.name]?.masked && !faces[f.name]?.hidden).map(f => ({ name: f.name, value: f.value })) });
}
function canShow(s) {
  if (s.kind === "trip") return s.stops?.length > 1 && s.stops.every(p => p.lat != null && p.lon != null);
  if (s.kind === "ip") return !!ipOf(s.value)?.found?.place;
  return isShape(s) || s.lat != null && s.lon != null;
}
/** Its line on the card; that of the title has a name no detail can have. */
const TITLE = " title", lineOf = s => s.field ?? TITLE;
/** The line that was chosen on a card. None: its map is closed, as it is at first. */
let viewed = { card: null, line: null };
function sightShown(i) {
  const all = (sightsOf(i) ?? []).filter(canShow);
  return viewed.card === i.uuid && all.find(s => lineOf(s) === viewed.line) || null;
}

// ── Time zones ──
const zoneOf = text => {
  const t = text.trim(), m = t.toUpperCase().replace("−", "-").replaceAll(" ", "").match(/^(?:UTC|GMT)(?:([+-])(\d{1,2})(?:[:H](\d{2})?)?)?$/);
  if (m) return m[1] ? +m[2] <= 14 ? { fixed: (m[1] === "-" ? -1 : 1) * (+m[2] * 60 + +(m[3] ?? 0)) } : null : { fixed: 0 };
  try { return { id: new Intl.DateTimeFormat("en", { timeZone: t }).resolvedOptions().timeZone }; } catch { return null; }
};
const clocks = new Map();
/** The minutes a zone is ahead of UTC, then. */
function ahead_(zone, at) {
  if (!clocks.has(zone)) clocks.set(zone, new Intl.DateTimeFormat("en-US", { timeZone: zone, hourCycle: "h23", year: "numeric", month: "numeric", day: "numeric", hour: "numeric", minute: "numeric" }));
  const p = Object.fromEntries(clocks.get(zone).formatToParts(at).map(x => [x.type, +x.value]));
  return Math.round((Date.UTC(p.year, p.month - 1, p.day, p.hour, p.minute) - Math.floor(at / 60000) * 60000) / 60000);
}
/** In winter and in summer. */
const seasons = zone => { const y = new Date().getUTCFullYear(); return [0, 6].map(m => ahead_(zone, Date.UTC(y, m, 10))); };
/** The zones that have the same hour. « UTC+1 » says nothing of the summer: those that have it in winter. */
function alike(z) {
  const all = Intl.supportedValuesOf("timeZone");
  if (z.fixed != null) return all.filter(id => Math.min(...seasons(id)) === z.fixed);
  const mine = seasons(z.id).join();
  return all.filter(id => seasons(id).join() === mine);
}
/** « UTC+1 (UTC+2 en été) » */
function offsetOf(z) {
  const [low, high] = z.fixed != null ? [z.fixed, z.fixed] : seasons(z.id).sort((a, b) => a - b);
  const told = m => m ? `UTC${m < 0 ? "−" : "+"}${Math.floor(Math.abs(m) / 60)}${m % 60 ? ":" + String(Math.abs(m) % 60).padStart(2, "0") : ""}` : "UTC";
  return low === high ? told(low) : tr("%@ (%@ en été)", told(low), told(high));
}

// ── Trips ──
/** How one travels, and the details that go with it. Kept in French in the detail « Transport », like the types. */
const WAYS = {
  "Avion": ["airplane", () => tr("Avion"), ["Aéroport de départ", "Aéroport d'arrivée"], ["Numéro de vol", "Compagnie", "Siège", "Réservation"]],
  "Train": ["tram", () => tr("Train"), ["Gare de départ", "Gare d'arrivée"], ["Numéro de train", "Compagnie", "Voiture et place", "Réservation"]],
  "Voiture": ["car", () => tr("Voiture"), ["Adresse de départ", "Adresse d'arrivée"], ["Plaque", "Conducteur", "Kilométrage", "Péages"]],
  "Bus": ["bus", () => tr("Bus"), ["Arrêt de départ", "Arrêt d'arrivée"], ["Numéro de ligne", "Compagnie", "Siège", "Réservation"]],
  "Bateau": ["ferry", () => tr("Bateau"), ["Port de départ", "Port d'arrivée"], ["Nom du bateau", "Numéro MMSI", "Compagnie", "Cabine", "Réservation"]],
  "À pied": ["figure.walk", () => tr("À pied"), ["Adresse de départ", "Adresse d'arrivée"], []],
};
const TRIP_FIELDS = ["Transport", "Départ", "Arrivée", "Date", "Heure de départ", "Heure d'arrivée", "Étapes"], SHARED = ["Compagnie", "Siège", "Réservation", "Adresse de départ", "Adresse d'arrivée"];
const isTrip = type => ["trajet", "trip"].includes((type ?? "").toLowerCase());
/** Without it, what is written says it: a flight number is a plane's. */
function wayOf(list) {
  const said_ = plainText((list.find(f => f.name === "Transport")?.value ?? "").trim());
  return Object.keys(WAYS).find(w => said_ && [plainText(w), plainText(WAYS[w][1]())].includes(said_)) ?? Object.keys(WAYS).find(w => [...WAYS[w][2], ...WAYS[w][3]].some(n => !SHARED.includes(n) && list.some(f => f.name === n))) ?? "Avion";
}
const tripDetails = way => [...WAYS[way][2], ...WAYS[way][3], "Voyageur"];
/** « 14:30 », « 14h30 », « 2:30 PM », « 06:15 +1 »: minutes, and days after. */
function hourOf(text) {
  const m = text.match(/^\s*(\d{1,2})\s*(?:[:hH.]\s*(\d{2})?)?\s*([aApP]\.?[mM]\.?)?\s*(?:\(?\+\s*(\d)\s*\p{L}*\)?)?\s*$/u);
  if (!m) return null;
  let h = +m[1];
  if (m[3]) { if (h > 12) return null; h = h % 12 + (m[3][0].toLowerCase() === "p" ? 12 : 0); }
  return h < 24 && +(m[2] ?? 0) < 60 ? { at: h * 60 + +(m[2] ?? 0), days: m[4] == null ? null : +m[4] } : null;
}
/** Only to know whether it is summer time there. */
function dayOf(text) {
  const t = (text ?? "").trim(), iso = t.match(/^(\d{4})-(\d{1,2})-(\d{1,2})$/), usual = t.match(/^(\d{1,2})[/.](\d{1,2})[/.](\d{4})$/), words = plainText(t).match(/^(\d{1,2})\S*\s+(?:de\s+)?([\p{L}.]+)\s+(?:de\s+)?(\d{4})$/u);
  if (iso) return [+iso[1], +iso[2], +iso[3]];
  if (usual) return [+usual[3], +usual[2], +usual[1]];
  if (words) for (const l of [lang, "fr", "en"]) for (let m = 0; m < 12; m++) if (plainText(new Intl.DateTimeFormat(l, { month: "long", timeZone: "UTC" }).format(Date.UTC(2024, m, 15))).startsWith(words[2].replace(".", ""))) return [+words[3], m + 1, +words[1]];
  const d = new Date();
  return [d.getFullYear(), d.getMonth() + 1, d.getDate()];
}
/** The hours of a trip, each of its own place, and how long it lasts. */
function tripOf(list, s) {
  const get = n => list.find(f => f.name === n)?.value.trim() || null, way = wayOf(list), [a, b] = WAYS[way][2], from = s?.stops?.[0], to = s?.stops?.at(-1);
  const x = hourOf(get("Heure de départ") ?? ""), y = hourOf(get("Heure d'arrivée") ?? ""), shown_ = h => `${String(Math.floor(h.at / 60)).padStart(2, "0")}:${String(h.at % 60).padStart(2, "0")}`;
  const t = { way, from: from?.name ?? get("Départ") ?? "", to: to?.name ?? get("Arrivée") ?? "", gate: get(a), end: get(b), leaves: x ? shown_(x) : get("Heure de départ"), arrives: y ? shown_(y) : get("Heure d'arrivée"), later: y?.days ?? 0, lasts: null };
  if (!x || !y || !from?.zone || !to?.zone) return t;
  const [year, month, day_] = dayOf(get("Date")), at = (h, zone, plus) => { const w = Date.UTC(year, month - 1, day_ + plus, 0, h.at); return w - ahead_(zone, w - ahead_(zone, w) * 60000) * 60000; };
  const start = at(x, from.zone, 0);
  // without « +1 », the first time it can be: across the date line, that may be the day before
  for (const n of y.days == null ? [-1, 0, 1, 2] : [y.days]) {
    const long = Math.round((at(y, to.zone, n) - start) / 60000);
    if (long <= 0) continue;
    const say = (n, unit) => n ? new Intl.NumberFormat(lang, { style: "unit", unit, unitDisplay: "narrow" }).format(n) : "";
    return { ...t, later: n, lasts: [say(Math.floor(long / 1440), "day"), say(Math.floor(long / 60) % 24, "hour"), say(long % 60, "minute")].filter(Boolean).join(" ") };
  }
  return t;
}
/** A trip shows its hours, instead of a line for each. */
/** With one that is masked or hidden, each has its line again. */
const hasClock = (i, faces = tree.faces.get(i.uuid) ?? {}) => { const has = n => (i.fields ?? []).some(f => f.name === n && f.value); return i.kind === "entity" && isTrip(i.entity_type) && !clockFields(i).some(n => faces[n]?.masked || faces[n]?.hidden) && (has("Départ") && has("Arrivée") || has("Heure de départ") || has("Heure d'arrivée")); };
const CLOCK = 58, clockFields = i => ["Départ", "Arrivée", "Heure de départ", "Heure d'arrivée", ...WAYS[wayOf(i.fields ?? [])][2]];
/** On the card: when it leaves, how long it lasts, when it arrives. A click changes a value. */
function clockFace(i) {
  const list = i.fields ?? [], t = tripOf(list, (sightsOf(i) ?? []).find(s => s.kind === "trip")), [a, b] = WAYS[t.way][2], has = n => list.some(f => f.name === n && f.value);
  const part = (text, tag, field) => { const e = el(tag, "", text); e.dir = "auto"; if (has(field)) { e.dataset.value = field; if (writable) e.title = tr("Clique pour modifier"); } return e; };
  const side_ = (hour, place_, gate, field, end, name, later) => {
    const h = part(hour ?? "—", "b", hour ? field : end);
    if (later) h.append(el("sup", "", `${later > 0 ? "+" : "−"}${Math.abs(later)} ${tr("j")}`));
    return el("span", "", h, part(gate ?? place_, "small", gate ? name : end));
  };
  return el("div", "clock", side_(t.leaves, t.from, t.gate, "Heure de départ", "Départ", a), el("span", "lasts", icon(WAYS[t.way][0], 11), t.lasts ?? "—"), side_(t.arrives, t.to, t.end, "Heure d'arrivée", "Arrivée", b, t.later));
}

// ── Where a place is ──
const quarters = new Map();
const plainName = t => plainText(t).split(/[^\p{L}\p{N}]+/u).filter(w => w && !["quartier", "le", "la", "les", "l", "de", "du", "des"].includes(w)).join(" ");
const pointOf = (x, y, v) => [v.lon + (x - v.x) / (v.degree * v.squeeze), (2 * Math.atan(Math.exp((v.north + (v.y - y) / (v.degree * v.squeeze)) * Math.PI / 180)) - Math.PI / 2) * 180 / Math.PI];
const namesIn = v => streets.parts(v).flatMap(t => t.piece.places.map(n => [n.name, pointOf(t.left + n.x * t.size / 4096, t.top + n.y * t.size / 4096, v)]));
/** `sure`: what was written was found, and not only its city. Null while it is looked for. */
function spotOf(s) {
  if (s.kind === "ip") { const p = ipOf(s.value)?.found?.place; return p ? { lat: p.lat, lon: p.lon, sure: false } : null; }
  if (s.lat == null) return null;
  const city = { lat: s.lat, lon: s.lon, sure: s.part == null };
  if (!streets.said() || s.part == null) return city;
  if (s.kind === "address") {
    if (s.around == null) return city;
    const r = streets.found(s);
    if (r?.at) return { lat: r.at.lat, lon: r.at.lon, sure: true };
    if (r && r !== "looking") return city;
    if (!r) streets.find([s]);
    return null;
  }
  if (s.kind !== "quarter") return city;
  const k = `${s.part}|${s.lat}|${s.lon}`;
  if (quarters.has(k)) return quarters.get(k) ?? city;
  // among the names the map has around the city: they are in the pieces of zoom 12
  const side_ = 2 * (s.around ?? 8) / 40075 / Math.cos(s.lat * Math.PI / 180) * 512 * 4096, v = ground.zoomed(s.lat, s.lon, 12.05, side_, side_);
  if (!streets.has(v)) { streets.want(v); return null; }
  const asked = plainName(s.part), found = asked && namesIn(v).find(([n]) => plainName(n) === asked);
  quarters.set(k, found ? { lat: found[1][1], lon: found[1][0], sure: true } : null);
  return quarters.get(k) ?? city;
}
/** The zoom a place is seen at from above. */
function zoomFor(s, big) {
  const n = s.people ?? 20000;
  return { ip: big ? 9.9 : 10.2, address: big ? 16.2 : 14.6, coordinates: big ? 16.2 : 14.6, quarter: big ? 15.4 : 13.6, district: big ? 14.9 : 13 }[s.kind] ?? (n > 1500000 ? 10.4 : n > 400000 ? 11.2 : n > 80000 ? 12 : n > 15000 ? 12.8 : 13.5) + (big ? 1.1 : 0);
}
const areas = new Map();
function areaOf(s) {
  const z = s.kind === "zone" && zoneOf(s.zone ?? s.value), ask = { kind: s.kind, ...s.country ? { country: s.country } : {}, ...s.key ? { key: s.key } : {}, ...z ? { zones: alike(z) } : {} }, k = JSON.stringify(ask);
  if (!areas.has(k)) areas.set(k, invoke("area", { ask }).catch(() => { areas.delete(k); return null; }));
  return areas.get(k);
}
const quarterReach = s => s.kind === "district" ? 0.0175 : 0.0085;
/** The ground of a quarter, up to half way to those beside it. */
function quarterGround(s, spot) {
  const beside = (s.beside ?? []).map(([lat, lon]) => [lon, lat]);
  // its own name is there too
  if (s.kind === "quarter") beside.push(...namesIn(ground.view(spot.lat, spot.lon, 1000, 1000, 500 / quarterReach(s))).map(([, p]) => p).filter(p => Math.abs(p[0] - spot.lon) + Math.abs(p[1] - spot.lat) > 0.0012));
  return ground.quarter({ lat: spot.lat, lon: spot.lon, half: quarterReach(s) }, beside);
}

// ── The small map ──
/** The squares that were made: turning one again asks for nothing. */
const squares_ = new Map();
/** Draws while its canvas is in the page, 24 times in a second. */
function lively(c, draw) {
  let last = 0, seen = false, over = false;
  const step = now => {
    if (over || seen && !c.isConnected) return;
    requestAnimationFrame(step);
    seen ||= c.isConnected;
    if (!seen || now - last < 40 || document.hidden || c.closest("#details") && document.querySelector("dialog.sight-sheet[open]")) return;
    last = now;
    draw(Date.now());
  };
  requestAnimationFrame(step);
  return () => { over = true; };
}
/** The dot that goes along the line of a trip, over its picture. */
function travels(c, base_, t, f, k, r) {
  const g = c.getContext("2d"), draw = now => {
    g.setTransform(1, 0, 0, 1, 0, 0);
    g.drawImage(base_, 0, 0);
    const n = now / 1000 % 7 / 5.6;
    if (n > 1 || calmly.matches) return;
    const [x, y] = t.along(f, n);
    g.setTransform(k, 0, 0, k, 0, 0);
    g.beginPath(); g.arc(x, y, r + 2, 0, 7); g.fillStyle = "#000"; g.fill();
    g.beginPath(); g.arc(x, y, r, 0, 7); g.fillStyle = "#fff"; g.fill();
  };
  c.width = base_.width; c.height = base_.height;
  draw(Date.now());
  return calmly.matches ? () => {} : lively(c, draw);
}
/** A square of ground that turns, streets from above, a shape in dots, or a trip. */
function sightPicture(s, w, h, way) {
  const c = el("canvas"), box = el("div", "sight", c), k = Math.min(3, Math.max(2, devicePixelRatio || 1));
  Object.assign(c.style, { width: w + "px", height: h + "px" });
  c.setAttribute("role", "img");
  c.setAttribute("aria-label", s.title);
  ground.start(c, w, h, k);
  let stop = null, turn = 0, seen = false, late = 0, best = 0;
  const run = f => { stop?.(); stop = f; };
  async function draw() {
    const mine = ++turn;
    if (s.kind === "trip") {
      const t = ground.trip(s.stops, (way ?? "Avion") === "Avion");
      if (!t) return;
      const f = t.frame(w, h, ground.FLAT, false), base_ = el("canvas");
      await t.draw(base_, f, k, false);
      if (mine === turn) run(travels(c, base_, t, f, k, 2.6));
      return;
    }
    if (isShape(s)) { const a = await areaOf(s); if (a) await ground.shape(c, w, h, k, a); return; }
    box.querySelector(".offer_")?.remove();
    if (streets.said() === null) box.append(el("span", "offer_", tr("Afficher les rues ?")));
    if (streets.said()) {
      const spot = spotOf(s);
      if (!streets.read()) streets.want(ground.zoomed(0, 0, 9, w, h));
      else if (spot && streets.reaches(spot.lat, spot.lon) && (isSquare(s) && spot.sure ? await square_(spot, mine) : flat_(spot))) return;
    }
    // without the streets, or before them: its country, and where it is there
    const p = s.kind === "ip" ? ipOf(s.value)?.found?.place : null, code = s.country ?? p?.country;
    if (best || !code) return;
    const a = await areaOf({ kind: "country", country: code }), sheet_ = el("canvas");
    if (!a) return;
    await ground.shape(sheet_, w, h, k, a, { at: s.kind === "ip" ? p && [p.lon, p.lat] : s.lon != null && [s.lon, s.lat], ring: s.kind === "ip" });
    if (!best) c.getContext("2d").setTransform(1, 0, 0, 1, 0, 0), c.getContext("2d").drawImage(sheet_, 0, 0);
  }
  function flat_(spot) {
    const v = ground.zoomed(spot.lat, spot.lon, zoomFor(s, false), w, h);
    if (!streets.has(v)) { streets.want(v); return false; }
    run(null);
    const g = ground.start(c, w, h, k);
    streets.still(g, v, k);
    g.setTransform(k, 0, 0, k, 0, 0);
    if (s.kind === "ip") ground.around(g, w / 2, h / 2, Math.min(w, h) * 0.3); else ground.point(g, w / 2, h / 2, 4.5);
    best = 1;
    return true;
  }
  async function square_(spot, mine) {
    const id = `${s.kind}|${s.value}|${spot.lat},${spot.lon}|${w}x${h}`;
    let b = squares_.get(id);
    if (!b) {
      const place_ = { lat: spot.lat, lon: spot.lon, half: s.kind === "address" ? 0.0021 : s.kind === "coordinates" ? 0.0031 : quarterReach(s) }, v = ground.over(place_);
      if (!streets.has(v)) { streets.want(v); return false; }
      const data = ["quarter", "district"].includes(s.kind) ? quarterGround(s, spot) : ground.houses(place_);
      b = data && ground.block(data, w, h);
      if (!b) return flat_(spot);
      squares_.set(id, b);
      // each holds a picture of its ground
      if (squares_.size > 12) { const [old, x] = squares_.entries().next().value; x.forget(); squares_.delete(old); }
    }
    if (mine !== turn) return true;
    best = 2;
    // the same moment for all of them, so that one that comes back does not jump
    const show = now => b.draw(c, k, calmly.matches ? 0.5 : now / 36000 % 1 * 2 * Math.PI);
    show(Date.now());
    run(calmly.matches ? null : lively(c, show));
    streets.also.delete(again);
    return true;
  }
  /** Something came: several pieces come at once. */
  function again() {
    seen ||= box.isConnected;
    if (seen && !box.isConnected) return streets.also.delete(again);
    clearTimeout(late);
    late = setTimeout(draw, 60);
  }
  if (s.kind !== "trip" && !isShape(s)) streets.also.add(again);
  draw();
  return box;
}

// ── In the details of a card ──
let pictured = null;
/** A preview that opens large. The same place keeps the same picture. */
function sightTop(i) {
  const s = sightShown(i);
  if (!s) { pictured = null; return null; }
  const way = s.kind === "trip" ? wayOf(i.fields ?? []) : null, k = JSON.stringify([i.uuid, s, way, streets.said()]);
  if (pictured?.k !== k) {
    const b = el("button", "seen", sightPicture(s, 298, 190, way));
    b.type = "button";
    b.title = tr("Ouvrir en grand");
    b.setAttribute("aria-label", `${s.title}, ${tr("Ouvrir en grand")}`);
    pictured = { k, b };
  }
  pictured.b.onclick = () => openSight(s, i);
  return pictured.b;
}
/** The button at the end of a line that names a place. */
function pin(on, look) {
  const b = el("span", on ? "leads pin on" : "leads pin", icon("pin", 9));
  b.dataset.look = look;
  b.title = tr("Voir sur la carte");
  return b;
}
/** On the cards of the graph: a pin at the end of each line that has a map, and the hours of the trips. */
function pinCards() {
  for (const e of $("cards").querySelectorAll(".card.entity")) {
    const i = byId(e.dataset.id), all = i && sightsOf(i);
    if (!all) continue;
    const maps = new Set(all.filter(canShow).map(lineOf)), on = detailed === i.uuid ? sightShown(i) : null, lit = l => !!on && lineOf(on) === l;
    e.querySelectorAll(".pin").forEach(p => p.remove());
    for (const v of e.querySelectorAll(".line .value[data-value]")) {
      const l = v.dataset.value, has = maps.has(l) && l !== "";
      if (has) { v.dataset.look = l; v.title = tr("Voir sur la carte"); v.after(pin(lit(l), l)); } else delete v.dataset.look;
    }
    if (maps.has(TITLE)) e.querySelector(".head").append(pin(lit(TITLE), TITLE));
    const clock = e.querySelector(".clock");
    if (clock) clock.replaceWith(clockFace(i));
  }
}
/** What is under the name of the card in its details: the map, and a pin on each line that has one. */
function fillSights() {
  const box = $("details"), i = byId(detailed);
  if (!i || box.hidden) return;
  const all = (sightsOf(i) ?? []).filter(canShow), on = sightShown(i), top = sightTop(i), slot = box.querySelector(".top");
  if (slot && slot.firstChild !== top) slot.replaceChildren(...top ? [top, el("div", "float bar shut_", closer(hideSight))] : []);
  const look = line => {
    const lit = !!on && lineOf(on) === line, b = tool("pin", lit ? tr("Fermer") : tr("Voir sur la carte"), () => lit ? hideSight() : showSight(i.uuid, line), 10);
    b.classList.add("pin_");
    b.classList.toggle("on", lit);
    b.setAttribute("aria-pressed", lit);
    return b;
  };
  box.querySelector("header .pin_")?.remove();
  if (all.some(s => lineOf(s) === TITLE)) box.querySelector("header .words").after(look(TITLE));
  for (const l of box.querySelectorAll(".fact[data-line]")) {
    l.querySelectorAll(".pin_").forEach(b => b.remove());
    const s = all.find(s => lineOf(s) === l.dataset.line);
    if (!s) continue;
    l.firstChild.append(look(l.dataset.line));
    if (writable && page === "graph" && cardOf(i.uuid)) { const p = tool("pencil", tr("Modifier"), () => openValue(i.uuid, l.dataset.line), 10); p.classList.add("pin_"); l.firstChild.append(p); }
  }
}
sightsCame.add(() => { if (!current) return; pinCards(); fillSights(); });
streets.also.add(() => { if (streets.said() !== pictured?.said) { if (pictured) pictured.said = streets.said(); fillSights(); } });
/** Closes the map over the details: nothing of its streets stays. */
function hideSight() {
  viewed = { card: null, line: null };
  if (page !== "places") streets.forget();
  fillSights();
  pinCards();
}
/** Shows a place of a card over its details. */
function showSight(u, line) {
  viewed = { card: u, line };
  if (page === "graph") select(u);
  openDetails(u);
  pinCards();
}

// ── The large map ──
const written = (lat, lon) => { const n = v => Math.abs(v).toLocaleString(lang, { minimumFractionDigits: 4, maximumFractionDigits: 4 }); return `${n(lat)}° ${lat < 0 ? "S" : "N"}, ${n(lon)}° ${lon < 0 ? tr("O") : "E"}`; };
function sightFacts(s, i, more) {
  const out = [], add = (n, v) => { if (v && v !== s.title) out.push([n, v]); };
  if (s.kind === "trip") {
    const t = tripOf(i?.fields ?? [], s);
    add(tr("Transport"), WAYS[t.way][1]()); add(tr("Durée"), t.lasts);
    add(tr("À vol d'oiseau"), new Intl.NumberFormat(lang, { style: "unit", unit: "kilometer", maximumFractionDigits: 0 }).format(ground.trip(s.stops, true)?.km ?? 0));
    add(tr("Étapes"), s.stops.slice(1, -1).map(p => p.name).join(", "));
    return out;
  }
  if (s.kind === "ip") { for (const f of ipDetails(s.value)) add(tr(f.name), f.value); return [...out, ...more?.facts ?? []]; }
  add(tr("Ville"), ["address", "coordinates", "quarter", "district", "postal"].includes(s.kind) && s.city);
  add(tr("Département"), s.department); add(tr("Région"), s.region_name?.replace(" Region", "").replace("Région ", "")); add(tr("Pays"), s.kind !== "country" && s.country_name);
  add(tr("Habitants"), s.people?.toLocaleString(lang));
  const z = zoneOf(s.zone ?? (s.kind === "zone" ? s.value : " ")), spot = isShape(s) && s.kind !== "postal" ? null : spotOf(s);
  add(tr("Fuseau horaire"), z && offsetOf(z));
  add(tr("Coordonnées"), spot && written(spot.lat, spot.lon));
  return out;
}
/** What the answer of a register says, in a few lines (RDAP). */
function registered({ data, relay, names }) {
  const facts = [], add = (n, v) => { if (typeof v === "string" && v) facts.push([n, v.slice(0, 120)]); }, people = l => (Array.isArray(l) ? l : []).flatMap(e => [e, ...people(e?.entities)]);
  const card = (role, key) => { for (const p of people(data.entities)) if (p?.roles?.includes?.(role)) for (const l of p.vcardArray?.at?.(-1) ?? []) if (l?.[0] === key && typeof l[3] === "string" && l[3]) return l[3]; };
  add(tr("Propriétaire"), card("registrant", "fn") ?? data.name);
  if (data.startAddress && data.endAddress) add(tr("Plage"), `${data.startAddress} – ${data.endAddress}`);
  add(tr("Contact pour les abus"), card("abuse", "email"));
  const day_ = new Date((Array.isArray(data.events) ? data.events : []).find(e => e?.eventAction === "registration")?.eventDate ?? NaN);
  add(tr("Enregistrée le"), isNaN(day_) ? "" : day_.toLocaleDateString(lang, { day: "numeric", month: "long", year: "numeric" }));
  add(tr("Nom DNS"), names?.slice(0, 2).join(", "));
  return { facts, relay };
}
/** The map fills its window; the name, the facts, the cross and the choice between 2D and 3D float over it. */
function openSight(s, i) {
  const c = el("canvas"), stage = el("div", "stage", c), about = el("aside", "float about_"), choice = el("div", "float bar choice_"), solid = isSquare(s) || s.kind === "trip";
  let deep = solid, more = null, asking = false, trouble = "", map = null;
  function tell() {
    const name = el("strong", "", s.title), lines = sightFacts(s, i, more), box = [name];
    name.dir = "auto";
    if (lines.length) box.push(el("dl", "", ...lines.flatMap(([n, v]) => { const d = el("dd", "", v); d.dir = "auto"; return [el("dt", "", n), d]; })));
    if (s.kind === "ip") {
      const a = ipOf(s.value);
      box.push(el("p", "", a?.kind !== "public" ? tr("Adresse d'un réseau privé : elle n'est nulle part sur la carte.") : more?.relay ? tr("C'est un relais Tor. Le lieu est celui du relais, pas de la personne.") : !a.found ? tr("Rien sur cette adresse sur cet appareil.") : tr("Trouvé sur cet appareil, sans rien demander à personne. La zone est estimée.")));
      if (a?.kind === "public" && !more) {
        const b = action(asking ? tr("Connexion par Tor…") : tr("Compléter par Tor"), "", async () => {
          asking = true; trouble = ""; tell();
          try { more = registered(await invoke("register", { ip: s.value })); } catch { trouble = tr("Les registres n'ont pas répondu par Tor."); }
          asking = false; tell();
        });
        b.disabled = asking;
        b.title = tr("Demande aux registres publics à qui est cette plage d'adresses. L'adresse elle-même n'est jamais contactée.");
        box.push(b);
      }
      if (trouble) box.push(el("p", "amber", trouble));
    }
    about.replaceChildren(...box);
  }
  function choose_() {
    choice.replaceChildren(...[["3D", tr("En relief"), true], ["2D", tr("Vu de dessus"), false]].map(([t, help, on]) => {
      const b = el("button", deep === on ? "tool on" : "tool", t);
      b.type = "button"; b.title = help; b.setAttribute("aria-pressed", deep === on);
      b.onclick = () => { deep = on; choose_(); map.solid(on); };
      return b;
    }));
  }
  const left = () => { map.end(); streets.over = null; if (page === "places") streets.changed(); };
  const d = sheet("sight-sheet", left, stage, about, el("div", "float bar shut_", closer(() => d.close())), solid ? choice : "");
  tell();
  choose_();
  map = s.kind === "trip" ? tripMap(stage, c, s, wayOf(i?.fields ?? []), deep) : isShape(s) ? shapeMap(stage, c, s) : streetMap(stage, c, s, deep && isSquare(s), tell);
  // a click beside the window closes it, as there is nothing to lose in it
  d.addEventListener("click", e => { if (e.target === d) d.close(); });
}
const sharp = () => Math.min(3, Math.max(2, devicePixelRatio || 1));
function resized(stage, act) { const o = new ResizeObserver(act); o.observe(stage); return () => o.disconnect(); }
/** A region, a country… alone, as large as it can be. */
function shapeMap(stage, c, s) {
  const end = resized(stage, async () => { const a = await areaOf(s); if (a && stage.clientWidth) await ground.shape(c, stage.clientWidth, stage.clientHeight, sharp(), a, { big: true }); });
  return { end, solid() {} };
}
/** Pulled, it turns and leans. */
function tripMap(stage, c, s, way, deep) {
  const t = ground.trip(s.stops, way === "Avion"), k = sharp();
  let look = { turn: 0.35, lean: 0.8 }, stop = null, held = null, busy = false, again = false;
  async function draw() {
    if (!t || !stage.clientWidth) return;
    if (busy) { again = true; return; }
    busy = true;
    const f = t.frame(stage.clientWidth, stage.clientHeight, deep ? look : ground.FLAT, true), base_ = el("canvas");
    await t.draw(base_, f, k, true);
    stop?.();
    stop = travels(c, base_, t, f, k, 4);
    busy = false;
    if (again) { again = false; requestAnimationFrame(draw); }
  }
  stage.onpointerdown = e => { if (deep && !e.button) { held = [e.clientX, e.clientY, look]; stage.setPointerCapture(e.pointerId); } };
  stage.onpointermove = e => { if (!held) return; look = { turn: held[2].turn + (e.clientX - held[0]) * 0.006, lean: Math.min(1.45, Math.max(0.35, held[2].lean + (e.clientY - held[1]) * 0.005)) }; draw(); };
  stage.onpointerup = stage.onpointercancel = () => { held = null; };
  const off = resized(stage, draw);
  stage.classList.toggle("still", !deep);
  return { end() { off(); stop?.(); }, solid(on) { deep = on; stage.classList.toggle("still", !on); draw(); } };
}
/** The streets, to go around in: the same map as the page « Lieux ». */
function streetMap(stage, c, s, deep, told) {
  const k = sharp(), layer = el("div", "float bar nearer_");
  let at = null, home = null, spot = null, outline = null, land = null, cities = [], held = null, due = 0, rest = 0, asked = "", over = false;
  streets.over = deep;
  const view_ = (a = at) => { const v = ground.zoomed(a.lat, a.lon, a.zoom, stage.clientWidth, stage.clientHeight); return { ...v, r: 0 }; };
  /** Where there are streets, one goes down to the houses. */
  const most = v => Math.log2(Math.max(320, streets.most(v.lon, v.north, v.squeeze)) * v.squeeze * 360 / 512);
  /** One stays around the place: never farther than twice what it is seen from at first, nor beside that. */
  function keep() {
    const v = view_(), all = view_(home), px = v.degree * v.squeeze, by = 1 / (all.degree * all.squeeze) - 1 / px, wide = Math.max(0, v.w / 2 * by), high = Math.max(0, v.h / 2 * by), hold = (x, n) => Math.max(-n, Math.min(n, x));
    const east = hold(((v.lon - home.lon + 540) % 360 + 360) % 360 - 180, wide), north = all.north + hold(v.north - all.north, high);
    at = { ...at, lon: ((home.lon + east + 540) % 360 + 360) % 360 - 180, lat: (2 * Math.atan(Math.exp(north * Math.PI / 180)) - Math.PI / 2) * 180 / Math.PI };
  }
  const soon = () => { due ||= requestAnimationFrame(() => { due = 0; if (!over) paint_(); }); };
  function follow() {
    const now = spotOf(s) ?? (at ? null : s.lat != null ? { lat: s.lat, lon: s.lon, sure: false } : null);
    if (now && (!spot || now.lat !== spot.lat || now.lon !== spot.lon)) {
      // it goes there the first time, then when its street was found
      at = { lat: now.lat, lon: now.lon, zoom: now.sure || !isSquare(s) ? zoomFor(s, true) : 12.6 };
      home = { ...at, zoom: at.zoom - 1 };
      spot = now;
      told();
    }
    if (!outline && spot?.sure && ["quarter", "district"].includes(s.kind)) {
      const v = ground.over({ lat: spot.lat, lon: spot.lon, half: quarterReach(s) });
      if (streets.has(v)) outline = quarterGround(s, spot)?.outline ?? []; else if (streets.read()) streets.want(v);
    }
    offer();
    soon();
  }
  const offer = () => {
    const there = stage.querySelector(".offer_");
    if (streets.said() !== null) return void there?.remove();
    if (!there) stage.append(el("div", "float offer_", el("strong", "", tr("Afficher les rues ?")), el("p", "", tr("Elles viennent du GitHub de Hush, par petits morceaux quand tu zoomes, et rien n'est gardé sur ton ordinateur. GitHub voit ton adresse IP et peut deviner la zone que tu regardes.")),
      el("div", "", action(tr("Non merci"), "", () => streets.choose(false)), action(tr("Afficher les rues"), "main", () => streets.choose(true)))));
  };
  const xy = (v, lon, lat) => [v.x + (((lon - v.lon + 540) % 360 + 360) % 360 - 180) * v.degree * v.squeeze, v.y - (Math.log(Math.tan(Math.PI / 4 + Math.max(-84.5, Math.min(84.5, lat)) * Math.PI / 360)) * 180 / Math.PI - v.north) * v.degree * v.squeeze];
  function paint_() {
    if (!at || !stage.clientWidth) return;
    const v = view_(), g = ground.start(c, v.w, v.h, k), px = v.degree * v.squeeze, half = v.w / 2 / px, shape = new Path2D(), letters = getComputedStyle(document.body).fontFamily;
    for (const r of land ?? []) {
      const mid = ((r.x - v.lon + 540) % 360 + 360) % 360 - 180, off = mid - r.x;
      if (Math.abs(mid) - (r.east - r.west) / 2 > half || xy(v, v.lon, r.north)[1] > v.h || xy(v, v.lon, r.south)[1] < 0) continue;
      let x = 1e9, y = 1e9;
      r.points.forEach(([lon, lat], n) => {
        const a = v.x + (lon + off) * px, b = xy(v, 0, lat)[1];
        if (n && Math.abs(a - x) + Math.abs(b - y) < 0.7) return;
        if (n) shape.lineTo(a, b); else shape.moveTo(a, b);
        [x, y] = [a, b];
      });
      shape.closePath();
    }
    const world = px * 360 * k;
    g.save(); g.clip(shape); g.setTransform(1, 0, 0, 1, 0, 0);
    streets.dots(g, k, v.x * k - (v.lon + 180) / 360 * world, v.y * k - (180 - v.north) / 360 * world, world, 0, 0, c.width, c.height, 1);
    g.restore();
    g.lineJoin = "round"; g.strokeStyle = "rgba(255, 255, 255, 0.28)"; g.lineWidth = 0.8;
    g.stroke(shape);
    const under = streets.draw(g, v, k), { take, free, write } = lettering(g);
    g.setTransform(k, 0, 0, k, 0, 0);
    g.textBaseline = "middle"; g.textAlign = "left"; g.direction = "ltr"; g.lineJoin = "round";
    if (outline?.length) {
      g.strokeStyle = "#f5f6f8"; g.lineWidth = 2;
      for (const r of outline) { g.beginPath(); r.forEach((p, i) => i ? g.lineTo(...xy(v, ...p)) : g.moveTo(...xy(v, ...p))); g.closePath(); g.stroke(); }
    } else if (spot) {
      const [x, y] = xy(v, spot.lon, spot.lat);
      // about 12 km, the farthest it was found to be
      if (s.kind === "ip") ground.around(g, x, y, Math.max(24, 12 / 40075 * 360 * v.degree));
      else {
        ground.point(g, x, y, 5);
        take([x - 9, y - 9, x + 9, y + 9]);
        g.font = `500 11.5px ${letters}`;
        const w = g.measureText(s.title).width;
        write(s.title, x + 12, y, w, "#f5f6f8");
      }
    }
    if (px > 18) {
      g.font = `11px ${letters}`;
      for (const n of cities) {
        const [x, y] = xy(v, n.lon, n.lat), w = g.measureText(n.name).width;
        if (x < 0 || y < 0 || x > v.w || y > v.h || n.name === s.title || !free(x - 3, y, w + 12)) continue;
        g.fillStyle = "#8e939c"; g.fillRect(x - 1.5, y - 1.5, 3, 3);
        write(n.name, x + 7, y, w, "#a5a9b1");
      }
    }
    if (under) streets.names(g, v, under, letters, { free, write, take, known: new Set([s.title.toLowerCase(), ...cities.map(n => n.name.toLowerCase())]) });
    clearTimeout(rest);
    rest = setTimeout(() => { if (!over && !held) settle_(); }, 90);
  }
  async function settle_() {
    const v = view_();
    streets.look(v);
    const px = v.degree * v.squeeze, wide = Math.min(179, v.w / 2 / px * 1.2), high = v.h / 2 / v.degree * 1.4, round_ = x => ((x + 540) % 360 + 360) % 360 - 180, box = { lat: [v.lat - high, v.lat + high], lon: [round_(v.lon - wide), round_(v.lon + wide)] }, id = JSON.stringify(box);
    if (id === asked) return;
    asked = id;
    const list = await invoke("cities_in", { lang, ...box, most: 60 }).catch(() => null);
    if (list && asked === id) { cities = list; soon(); }
  }
  function slide(x, y) { const v = view_(), px = v.degree * v.squeeze; const [lon, lat] = pointOf(v.x - x, v.y - y, v); if (px) at = { ...at, lon: ((lon + 540) % 360 + 360) % 360 - 180, lat: Math.max(-80, Math.min(80, lat)) }; }
  function closer__(f, x = stage.clientWidth / 2, y = stage.clientHeight / 2) {
    if (!at) return;
    const v = view_(), was = pointOf(x, y, v);
    // where there are no streets, one goes no closer, but is not sent back
    at = { ...at, zoom: Math.min(Math.max(at.zoom, most(v)), Math.max(home.zoom, at.zoom + Math.log2(f))) };
    const [a, b] = xy(view_(), ...was);
    slide(x - a, y - b);
    keep();
    soon();
  }
  stage.onpointerdown = e => { if (e.button || e.target.closest(".offer_")) return; held = [e.clientX, e.clientY]; stage.setPointerCapture(e.pointerId); stage.classList.add("drag"); };
  stage.onpointermove = e => { if (!held || !at) return; slide(e.clientX - held[0], e.clientY - held[1]); held = [e.clientX, e.clientY]; keep(); soon(); };
  stage.onpointerup = stage.onpointercancel = () => { held = null; stage.classList.remove("drag"); soon(); };
  stage.addEventListener("wheel", e => { e.preventDefault(); const r = stage.getBoundingClientRect(), n = e.deltaMode === 1 ? 30 : e.deltaMode === 2 ? 400 : 1; closer__(Math.exp(-Math.max(-240, Math.min(240, e.deltaY * n)) * (e.ctrlKey ? 0.012 : 0.0025)), e.clientX - r.left, e.clientY - r.top); }, { passive: false });
  layer.append(tool("minus", tr("Réduire"), () => closer__(1 / 1.8), 15), tool("plus", tr("Agrandir"), () => closer__(1.8), 15));
  stage.after(layer);
  streets.also.add(follow);
  const off = resized(stage, soon);
  ground.readLand().then(l => { land = l; soon(); }, () => {});
  follow();
  return { end() { over = true; off(); streets.also.delete(follow); }, solid(on) { streets.over = on; soon(); } };
}
