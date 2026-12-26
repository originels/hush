#!/usr/bin/env python3
"""Writes core/crates/hush-core/src/vault/places.bin: the countries, their regions and the cities Hush knows without Internet;
outlines.bin beside it: the land, as the page « Lieux » draws it; and areas.bin: which part of its country each city is in.

    python3 -I scripts/places.py <folder>     the folder holds the files below, already downloaded

From GeoNames (https://download.geonames.org/export/dump/, CC BY 4.0): cities5000.zip, alternateNamesV2.zip,
admin1CodesASCII.txt, countryInfo.txt. From Natural Earth (https://www.naturalearthdata.com, public domain):
ne_50m_admin_0_countries.zip, for the outlines and where a country is best written on a map.

One line for each place, its columns between tabs, the whole deflated:
  country: C, its two letters, its three letters, latitude, longitude, names
  region:  R, country, code, names
  city:    country, region code, latitude, longitude, inhabitants, names; the largest first
The names are one column, the usual one first, then one for each of LANGS, left out from the last one that says something
new. A column holds the name to show, then the others it goes by, between « | »; empty, it is the usual name.

outlines.bin, deflated too, has one line for each country: its two letters, how many degrees wide its largest land is, then
its rings between « ; ». A ring is a list of whole numbers, in hundredths of a degree: the longitude and the latitude of its
first point, then what to add for each of the next ones.

areas.bin has one line for all the cities of a part of a country: P, the two letters of the country, the code of its region,
that of the part of the region, its time zone, then the longitude and the latitude of each city in hundredths of a degree, the
first one whole and what to add for each of the next ones. Then one line for each quarter: Q, country, latitude, longitude, names.
"""
import csv
import io
import os
import re
import struct
import sys
import zipfile
import zlib

LANGS = ["ar", "de", "en", "es", "fa", "fr", "pt", "ru", "tr", "zh"]
SAME = {"pt-BR": "pt", "zh-CN": "zh", "zh-Hans": "zh"}
# a part of a city, or one that is gone, is not a city of its own
LEFT_OUT = {"PPLX", "PPLH", "PPLQ", "PPLW", "PPLCH"}
MOST = 4
# said of the wrong country in GeoNames: « Austria », in Persian, of Poland
WRONG = {("798544", "اتریش")}
# in the sea in GeoNames, on the 17th of December 2026: where it is
MOVED = {"2262912": ("38.7979", "-9.3882")}
VAULT = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "core", "crates", "hush-core", "src", "vault")


def table(text):
    return csv.reader(text, delimiter="\t", quoting=csv.QUOTE_NONE)


def inside(folder, archive, name):
    return io.TextIOWrapper(zipfile.ZipFile(os.path.join(folder, archive)).open(name), encoding="utf-8", newline="\n")


def dbf(data):
    """The rows of a dBase table, as Natural Earth has them."""
    count, head, size = struct.unpack("<IHH", data[4:12])
    columns, at = [], 32
    while data[at] != 13:
        columns.append((data[at:at + 11].split(b"\0")[0].decode(), data[at + 16]))
        at += 32
    for n in range(count):
        row, at = {}, head + n * size + 1
        for name, wide in columns:
            row[name] = data[at:at + wide].decode("utf-8", "replace").strip(" \0")
            at += wide
        yield row


def shapes(data):
    """The rings of each record of a shapefile of polygons, in the order of its table."""
    at = 100
    while at < len(data):
        size = struct.unpack(">i", data[at + 4:at + 8])[0] * 2
        body = data[at + 8:at + 8 + size]
        at += 8 + size
        if struct.unpack("<i", body[:4])[0] != 5:
            yield []
            continue
        parts, points = struct.unpack("<ii", body[36:44])
        starts = list(struct.unpack(f"<{parts}i", body[44:44 + 4 * parts])) + [points]
        flat = struct.unpack(f"<{2 * points}d", body[44 + 4 * parts:44 + 4 * parts + 16 * points])
        yield [list(zip(flat[2 * a:2 * b:2], flat[2 * a + 1:2 * b:2])) for a, b in zip(starts, starts[1:])]


def outline(rings):
    """How wide the largest ring is, and all of them as they are written."""
    widest, written = (0, 0), []
    for ring in rings:
        points = []
        for lon, lat in ring:
            p = (round(lon * 100), round(lat * 100))
            if not points or points[-1] != p:
                points.append(p)
        if len(points) < 4:
            continue
        (left, right), (low, high) = [(min(c), max(c)) for c in zip(*points)]
        widest = max(widest, ((right - left) * (high - low), right - left))
        steps = list(points[0]) + [n for a, b in zip(points, points[1:]) for n in (b[0] - a[0], b[1] - a[1])]
        written.append(" ".join(map(str, steps)))
    return widest[1] / 100, ";".join(written)


def write(name, lines):
    text = "\n".join("\t".join(line) for line in lines).encode()
    squeeze = zlib.compressobj(9, zlib.DEFLATED, -15, 9)
    data = squeeze.compress(text) + squeeze.flush()
    with open(os.path.join(VAULT, name), "wb") as f:
        f.write(data)
    print(f"{name}: {len(text) / 1e6:.1f} MB, {len(data) / 1e6:.2f} MB deflated")


def clean(name):
    """« Springfield, Illinois » as the name of a city: what follows the comma only tells it from the others."""
    return " ".join(re.split("[,،，]", name)[0].replace("|", " ").split())


def names(usual, others, more=()):
    """The columns of names of a place. `others`: language -> [(rank, name)]."""
    usual, columns = clean(usual), []
    for lang in LANGS:
        found = list(dict.fromkeys(clean(n) for _, n in sorted(others.get(lang, []), key=lambda x: x[0]) if clean(n)))[:MOST]
        columns.append("" if found in ([], [usual]) else "|".join(found))
    while columns and not columns[-1]:
        columns.pop()
    first = "|".join(dict.fromkeys([usual] + [clean(m) for m in more if clean(m)]))
    return [first] + columns


def areas(folder):
    """The parts of the countries, told by the cities that are in them, and the quarters GeoNames has apart from their city."""
    parts, quarters = {}, []
    for r in table(inside(folder, "cities5000.zip", "cities5000.txt")):
        lat, lon = map(float, MOVED.get(r[0], r[4:6]))
        parts.setdefault((r[8], r[10], r[11] if r[8] == "FR" else "", r[17]), set()).add((round(lon * 100), round(lat * 100)))
        if r[7] == "PPLX":
            quarters.append((-int(r[14]), ["Q", r[8], f"{lat:.4f}", f"{lon:.4f}", "|".join(dict.fromkeys(clean(n) for n in [r[1], r[2]] + r[3].split(",")[:MOST] if clean(n)))]))
    lines = []
    for key, points in sorted(parts.items()):
        points = sorted(points)
        steps = list(points[0]) + [n for a, b in zip(points, points[1:]) for n in (b[0] - a[0], b[1] - a[1])]
        lines.append(["P", *key, " ".join(map(str, steps))])
    write("areas.bin", lines + [q for _, q in sorted(quarters, key=lambda q: q[0])])


def main(folder):
    areas(folder)
    here = lambda name: os.path.join(folder, name)
    with open(here("countryInfo.txt"), encoding="utf-8") as f:
        countries = [r for r in table(line for line in f if not line.startswith("#")) if len(r) > 16 and r[16]]
    with open(here("admin1CodesASCII.txt"), encoding="utf-8") as f:
        regions = list(table(f))
    cities = [r for r in table(inside(folder, "cities5000.zip", "cities5000.txt")) if r[7] not in LEFT_OUT]
    for r in cities:
        r[4:6] = MOVED.get(r[0], r[4:6])
    wanted = {r[16] for r in countries} | {r[3] for r in regions} | {r[0] for r in cities}
    others = {}
    for r in table(inside(folder, "alternateNamesV2.zip", "alternateNamesV2.txt")):
        lang = SAME.get(r[2], r[2])
        if r[1] not in wanted or lang not in LANGS or r[6] == "1" or r[7] == "1" or len(r[3]) > 80 or (r[1], r[3]) in WRONG:
            continue
        # the one people prefer, in the language itself before one of its countries, the oldest entry first
        rank = (r[4] != "1", r[5] == "1", r[2] != lang, int(r[0]))
        others.setdefault(r[1], {}).setdefault(lang, []).append((rank, r[3]))
    written = {}
    archive = zipfile.ZipFile(here("ne_50m_admin_0_countries.zip"))
    outlines = []
    for row, rings in zip(dbf(archive.read("ne_50m_admin_0_countries.dbf")), shapes(archive.read("ne_50m_admin_0_countries.shp"))):
        written.setdefault(row["ISO_A2_EH"], (float(row["LABEL_Y"]), float(row["LABEL_X"])))
        wide, line = outline(rings)
        # a land without a code of its own is drawn, not named
        outlines.append([row["ISO_A2_EH"] if row["ISO_A2_EH"] != "-99" else "", f"{wide:.1f}", line])
    cities.sort(key=lambda r: (-int(r[14]), int(r[0])))
    lines, unplaced = [], []
    for r in countries:
        at = written.get(r[0])
        if not at:
            # too small for that map: its capital, else its largest city
            of = [c for c in cities if c[8] == r[0]]
            of = [c for c in of if c[7] == "PPLC"] or of
            if not of:
                unplaced.append(r[4])
                continue
            at = (float(of[0][4]), float(of[0][5]))
        lines.append(["C", r[0], r[1], f"{at[0]:.2f}", f"{at[1]:.2f}"] + names(r[4], others.get(r[16], {})))
    count = len(lines)
    for r in regions:
        country, code = r[0].split(".", 1)
        lines.append(["R", country, code] + names(r[1], others.get(r[3], {}), [r[2]]))
    for r in cities:
        lines.append([r[8], r[10], f"{float(r[4]):.3f}", f"{float(r[5]):.3f}", r[14]] + names(r[1], others.get(r[0], {}), [r[2]]))
    write("places.bin", lines)
    write("outlines.bin", outlines)
    print(f"{count} countries, {len(regions)} regions, {len(cities)} cities, {len(outlines)} outlines")
    if unplaced:
        print("left out, without a city: " + ", ".join(unplaced))


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main(sys.argv[1])
