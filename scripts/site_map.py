#!/usr/bin/env python3
"""Makes the map of the block « Where » of the site, docs/assets/map.json, from what the app itself draws.

    python3 -I scripts/site_map.py <vault> <streets>

<vault>: the folder of outlines.bin and places.bin (core/crates/hush-core/src/vault). <streets>: a folder that keeps what
was read of https://github.com/originels/hush, in the releases « map-… ». Only the pieces around the place shown are asked for. The land is
from Natural Earth, the names of the cities from GeoNames, the streets and buildings from OpenStreetMap.
"""
import json
import math
import sys
import urllib.request
import zlib
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "docs/assets/map.json"
FROM = "https://github.com/originels/hush/releases/download/"
# where the block goes down to: Main Street, Gibraltar
LON, LAT = -5.35320, 36.13760
LANGS = ["ar", "de", "en", "es", "fa", "fr", "pt", "ru", "tr", "zh"]
STREETS, BUILT = [8, 10, 12, 14], [14]
# as in piece.rs: areas up to GREEN, then lines
GREEN, PATH, VILLAGE = 1, 4, 10


def inflate(data):
    return zlib.decompress(data, -15)


# ── The land ──
def rings_of(vault):
    for line in inflate((vault / "outlines.bin").read_bytes()).decode().split("\n"):
        code, wide, rings = line.split("\t")
        for ring in rings.split(";"):
            x = y = 0
            points, n = [], list(map(int, ring.split()))
            for i in range(0, len(n), 2):
                x, y = x + n[i], y + n[i + 1]
                points.append((x, y))
            yield points


def dots(rings, step=150):
    """Points spread evenly over the land: those of the app (atlas.rs)."""
    rows = {lat: [] for lat in range(-8400, 8401, step)}
    for ring in rings:
        for a, b in zip(ring, ring[1:] + ring[:1]):
            low, high = (a, b) if a[1] < b[1] else (b, a)
            first = -8400 + -(-(low[1] + 8400) // step) * step
            for lat in range(max(first, -8400), min(high[1], 8401), step):
                rows[lat].append(low[0] + (high[0] - low[0]) * (lat - low[1]) / (high[1] - low[1]))
    out = []
    for n, (lat, met) in enumerate(rows.items()):
        met.sort()
        around = round(240 * math.cos(math.radians(lat / 100)))
        for k in range(around):
            lon = -18000 + (k + (n % 2) / 2) * 36000 / around
            if sum(x <= lon for x in met) % 2:
                out += [round(lon), lat]
    return out


def coast(rings):
    """The outlines, coarse far from the place and whole near it. Two countries keep the same points: borders still meet."""
    def cell(p):
        away = max(abs(p[0] / 100 - LON) * 0.8, abs(p[1] / 100 - LAT))
        step = 0 if away < 9 else 20 if away < 22 else 55
        return step and (step, p[0] // step, p[1] // step)
    kept = {}
    for ring in rings:
        for p in ring:
            k = cell(p)
            if k:
                kept[k] = min(kept.get(k, p), p)
    out = []
    for ring in rings:
        less = [p for i, p in enumerate(ring) if i in (0, len(ring) - 1) or not cell(p) or kept[cell(p)] == p]
        xs, ys = [p[0] for p in less], [p[1] for p in less]
        if len(less) > 3 and (max(xs) - min(xs) > 60 or max(ys) - min(ys) > 60 or not cell(less[0])):
            out.append(steps(less))
    return out


def steps(points):
    out, x, y = [], 0, 0
    for a, b in points:
        out += [a - x, b - y]
        x, y = a, b
    return out


def cities(vault):
    found = []
    for line in inflate((vault / "places.bin").read_bytes()).decode().split("\n"):
        c = line.split("\t")
        if c[0] in ("C", "R") or len(c) < 6:
            continue
        lat, lon = float(c[2]), float(c[3])
        if abs(lon - LON) < 9 and abs(lat - LAT) < 5.5:
            names = [n.split("|")[0] for n in c[5:]]
            found.append([round(lon, 3), round(lat, 3), names[0], {lang: n for lang, n in zip(LANGS, names[1:]) if n and lang != "pt"}])
    return found[:70]


# ── The streets ──
def varint(b, at):
    n = by = 0
    while True:
        c = b[at]
        at += 1
        n |= (c & 127) << by
        by += 7
        if c < 128:
            return n, at


class Reader:
    def __init__(self, data):
        self.b, self.at = data, 0

    def number(self):
        n, self.at = varint(self.b, self.at)
        return n

    def signed(self):
        n = self.number()
        return n >> 1 ^ -(n & 1)

    def byte(self):
        self.at += 1
        return self.b[self.at - 1]

    def points(self):
        x = y = 0
        out = []
        for _ in range(self.number()):
            x, y = x + self.signed(), y + self.signed()
            out.append((x, y))
        return out


def unpack(data):
    r = Reader(inflate(data))
    names = [""]
    for _ in range(r.number()):
        n = r.number()
        names.append(r.b[r.at:r.at + n].decode())
        r.at += n
    lines = [(r.byte(), names[r.number()], r.points()) for _ in range(r.number())]
    places = [(r.byte(), names[r.number()], r.signed(), r.signed()) for _ in range(r.number())]
    houses = []
    if r.at < len(r.b):
        houses = [(r.number(), r.number(), [r.points() for _ in range(r.number())]) for _ in range(r.number())]
    return lines, places, houses


def label(kind, name, p):
    """The name of a street, on its longest straight part (piece.rs)."""
    start, best = 0, (0, 0, 0)
    for k in range(1, len(p)):
        while start + 1 < k:
            (ax, ay), (bx, by) = p[start], p[k]
            x, y = bx - ax, by - ay
            long = max(1, math.hypot(x, y))
            if max(abs((cx - ax) * y - (cy - ay) * x) / long for cx, cy in p[start:k]) < max(long * 0.04, 6):
                break
            start += 1
        long = math.dist(p[k], p[start])
        if long > best[0]:
            best = (long, start, k)
    long, a, b = best[0], p[best[1]], p[best[2]]
    x, y = (a[0] + b[0]) / 2, (a[1] + b[1]) / 2
    if long < 60 or not (0 <= x < 4096 and 0 <= y < 4096):
        return None
    if b < a:
        a, b = b, a
    return [kind, name, round(x), round(y), round(math.atan2(b[1] - a[1], b[0] - a[0]), 3), round(long)]


class Files:
    def __init__(self, folder):
        self.folder, self.lists, self.bounds, self.read = folder, {}, {}, 0

    def get(self, url, name, span=None):
        kept = self.folder / name.replace("/", "_")
        if not kept.exists():
            ask = urllib.request.Request(url, headers={"User-Agent": "Hush"})
            if span:
                ask.add_header("Range", f"bytes={span[0]}-{span[1] - 1}")
            with urllib.request.urlopen(ask, timeout=30) as answer:
                if span and answer.status != 206:
                    sys.exit("GitHub sent the whole file")
                kept.write_bytes(answer.read())
            self.read += kept.stat().st_size
        return kept.read_bytes()

    def piece(self, what, levels, z, x, y):
        if what not in self.lists:
            data = json.loads(self.get(f"{FROM}map-lists/{what}.json", what + ".json"))
            self.lists[what] = {(a, b): (name, at) for name, all_ in data["zones"].items() for a, b, at in all_}
        side = 1 << z - 8
        zone = (x // side, y // side)
        if zone not in self.lists[what]:
            return None
        name, at = self.lists[what][zone]
        url, short = f"{FROM}{name}.streets", f"{what}-{zone[0]}-{zone[1]}"
        if (what, zone) not in self.bounds:
            head = self.get(url, short + "-head", (at, at + (16 << 10)))
            assert head[:8] == b"hushst01"
            long = 12 + int.from_bytes(head[8:12], "little")
            if long > len(head):
                head = self.get(url, short + "-long", (at, at + long))
            sizes, here, spans = Reader(inflate(head[12:long])), at + long, []
            for _ in range(sum(4 ** (l - 8) for l in levels)):
                n = sizes.number()
                spans.append((here, here + n))
                here += n
            self.bounds[what, zone] = spans
        before = sum(4 ** (l - 8) for l in levels if l < z)
        span = self.bounds[what, zone][before + (y % side) * side + x % side]
        return unpack(self.get(url, f"{short}-{z}-{x}-{y}", span)) if span[0] < span[1] else None


def near(points, reach):
    return any(-reach <= x <= 4096 + reach and -reach <= y <= 4096 + reach for x, y in points)


def pieces(files):
    out = {"streets": [], "houses": []}
    for z in (10, 12, 14):
        n = 2 ** z
        cx = (LON + 180) / 360 * n
        cy = (1 - math.asinh(math.tan(math.radians(LAT))) / math.pi) / 2 * n
        # what the block shows of this level, when it is seen from the farthest: 1180 × 760 points, a tile being 362
        wide, high = (1.65, 1.1)
        for y in range(math.floor(cy - high), math.floor(cy + high) + 1):
            for x in range(math.floor(cx - wide), math.floor(cx + wide) + 1):
                p = files.piece("zones", STREETS, z, x, y)
                if p:
                    kinds, labels = {}, []
                    for kind, name, points in p[0]:
                        if kind == PATH and z < 14:
                            continue
                        kinds.setdefault(kind, []).append(steps(points))
                        if name and 2 <= kind < VILLAGE and z > 10:
                            labels.append(label(kind, name, points))
                    labels = sorted(filter(None, labels), key=lambda l: (-l[0], -l[5]))
                    out["streets"].append([z, x, y, sorted(kinds.items()), labels, [q for q in p[1] if z > 10 or q[0] == VILLAGE]])
                # the buildings are only seen from near
                if z == 14 and abs(x + 0.5 - cx) < 1.4 and abs(y + 0.5 - cy) < 1.2:
                    p = files.piece("buildings", BUILT, z, x, y)
                    if p:
                        out["houses"].append([z, x, y, sorted((k, [steps(l[2]) for l in p[0] if l[0] == k]) for k in {l[0] for l in p[0]}),
                                              [[h or b + 9, b, [steps(r) for r in rings]] for h, b, rings in p[2]]])
    return out


def main():
    vault, kept = Path(sys.argv[1]), Path(sys.argv[2])
    rings, files = list(rings_of(vault)), Files(kept)
    land = {"at": [LON, LAT], "rings": coast(rings), "dots": steps(list(zip(*[iter(dots(rings))] * 2))), "cities": cities(vault)}
    town = pieces(files)
    for part in (land, town):
        for k, v in part.items():
            s = json.dumps(v, ensure_ascii=False, separators=(",", ":")).encode()
            print(f"{k}: {len(s) // 1024} KB, {len(zlib.compress(s, 9)) // 1024} KB sent")
    OUT.write_text(json.dumps({**land, **town}, ensure_ascii=False, separators=(",", ":")) + "\n")
    print(f"{files.read // 1024} KB downloaded")


main()
