#!/usr/bin/env python3
"""What the Windows app shares with the Mac app, written in ui/gen (not in git):

    python3 apps/windows/prepare.py

The Mac app stays the only place where these are kept: logos (apps/mac/Resources/logos), the types of cards and
details with their icons (EntityTypes.swift, Brands.swift, DetailFields.swift), and the translations (i18n/).
"""
import json
import os
import re
import shutil

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
MAC = os.path.join(ROOT, "apps", "mac")
GEN = os.path.join(HERE, "ui", "gen")


def read(*path):
    with open(os.path.join(*path), encoding="utf-8") as f:
        return f.read()


def pairs(text, name, at_least):
    """`Name(key: "…", symbol: "…"` in a Swift file."""
    found = dict(re.findall(name + r'\(key: "([^"]+)",\s*symbol: "([^"]+)"', text))
    assert len(found) >= at_least, f"{name}: {len(found)} found, the Swift file has changed"
    return found


views = os.path.join(MAC, "Sources", "Views")
design = os.path.join(MAC, "Sources", "DesignSystem")
fields = read(views, "DetailFields.swift")
brands = dict(re.findall(r'\("([^"]+)", "([a-z0-9]+)"\)', read(design, "Brands.swift")))
assert len(brands) > 300, f"brands: {len(brands)} found, the Swift file has changed"
hints = [[re.findall(r'"([^"]+)"', words), symbol] for words, symbol in re.findall(r'\(\[([^\]]+)\], "([^"]+)"\)', fields)]
everyday = re.findall(r'"([^"]+)"', re.search(r"everyday: Set = \[(.*?)\]", fields, re.S)[1])
assert len(hints) > 20 and len(everyday) > 20, "DetailFields.swift has changed"

entities = read(design, "EntityTypes.swift")
STR = r'"((?:[^"\\]|\\.)*)"'
# the families of types, in the order of the menu, with what each type is for and an example
families = [[label, [name for name, _ in re.findall(r'\("([^"]+)", "([a-z0-9]+)"\)', body)]]
            for label, body in re.findall(r'BrandFamily\(id: "[^"]+", symbol: "[^"]+", label: tr\("([^"]+)"\), brands: \[(.*?)\n        \]\)', read(design, "Brands.swift"), re.S)]
assert sum(len(b) for _, b in families) == len(brands), "Brands.swift has changed"
groups = [[label, re.findall(r'EntityKind\(key: "([^"]+)"', body)]
          for label, body in re.findall(r'EntityGroup\(id: "[^"]+", symbol: "[^"]+", label: tr\("([^"]+)"\), kinds: \[(.*?)\n        \]\)', entities, re.S)]
assert len(groups) == 6, f"groups: {len(groups)} found, EntityTypes.swift has changed"
# an account on any other site comes first among the networks
families[0][1].insert(0, "compte")
groups = groups[:-1] + families + groups[-1:]
about = {}
for part in entities.split('EntityKind(key: "')[1:]:
    key, rest = part.split('"', 1)
    text = {k: m[1] for k in ("hint", "example") if (m := re.search(k + r": (?:tr\()?" + STR, rest))}
    about[key] = [text.get("hint", ""), text.get("example", "")]
# the coins, wallets and exchanges: an address rather than a name, and the short names of the coins
swift = read(design, "Brands.swift")
wallets = [n for f in re.findall(r'BrandFamily\(id: "(?:crypto|wallets)".*?\n        \]\)', swift, re.S) for n, _ in re.findall(r'\("([^"]+)", "([a-z0-9]+)"\)', f)]
tickers = dict(re.findall(r'"([^"]+)": "([^"]+)"', re.search(r"tickers: \[String: String\] = \[(.*?)\n    \]", swift, re.S)[1]))
assert len(wallets) > 100 and set(tickers) <= set(wallets), "Brands.swift has changed"
about |= {n: [tickers.get(n, ""), "Adresse du portefeuille"] for n in wallets}
assert about["personne"][0] and about["ip"][1], "EntityTypes.swift has changed"
suggest = {k: re.findall(STR, l.replace("source", '"Source"').replace("link", '"Lien"'))
           for k, l in re.findall(r'case "([^"]+)":\s*\[([^\]]+)\]', fields[fields.index("static func suggestions"):])}
suggest[""] = re.findall(STR, re.search(r"default: \[([^\]]+)\]", fields[fields.index("static func suggestions"):])[1])
assert len(suggest) > 20, "DetailFields.swift has changed"

# the sites of the known services: « name.com », but for those listed apart
sites = dict(re.findall(r'"([a-z0-9]+)": "([^"]*)"', re.search(r"sites: \[String: String\] = \[(.*?)\n    \]", read(design, "WebLink.swift"), re.S)[1]))
assert len(sites) > 100, f"sites: {len(sites)} found, WebLink.swift has changed"
hosts = sorted({h for l in sites.values() for h in l.split()} | {b + ".com" for b in brands.values() if b not in sites})

data = {
    "version": json.loads(read(HERE, "app", "tauri.conf.json")).get("version") or re.search(r'^version = "([^"]+)"', read(HERE, "Cargo.toml"), re.M)[1],
    "hosts": hosts,
    "brands": brands,
    "groups": groups,
    "about": about,
    "suggest": suggest,
    "wallets": wallets,
    "tickers": tickers,
    "types": pairs(entities, "EntityKind", 20),
    "fields": pairs(fields.replace("key: source,", 'key: "Source",').replace("key: link,", 'key: "Lien",').replace("key: tags,", 'key: "Étiquettes",'), "FieldKind", 40),
    "hints": hints,
    "everyday": everyday,
}

# every icon the Mac names has a drawing here
drawn = set(re.findall(r'"([^"]+)":\s*"', read(HERE, "ui", "icons.js")))
named = set(data["types"].values()) | set(data["fields"].values()) | {s for _, s in hints}
lost = sorted(s for s in named if re.sub(r"\.fill$", "", s) not in drawn and not s.startswith("logo:"))
assert not lost, f"no drawing in ui/icons.js for: {lost}"

# the texts these screens use, and the names of the types and details
ui = "".join(read(HERE, "ui", f) for f in ("app.js", "edit.js", "files.js", "frame.js", "graph.js", "draw.js", "history.js", "members.js", "sync.js", "projects.js", "receive.js", "explore.js", "side.js", "chart.js", "timeline.js", "streets.js", "places.js", "ground.js", "sights.js", "settings.js", "update.js", "welcome.js", "index.html"))
used = set(re.findall(r'tr\("((?:[^"\\]|\\.)+)"', ui)) | set(re.findall(r'data-tr="([^"]+)"', ui))
used |= {label for label, _ in groups} | {t for pair in about.values() for t in pair}
used |= set(data["types"]) | set(data["fields"]) | set(re.findall(r'label: tr\("([^"]+)"\)', read(design, "EntityTypes.swift")))
core = {l for l in read(ROOT, "i18n", "core.txt").splitlines() if l and not l.startswith("#")}
own = json.loads(read(HERE, "strings.json"))

lang, missing = {}, set()
for name in sorted(os.listdir(os.path.join(ROOT, "i18n"))):
    if not name.endswith(".json"):
        continue
    code = name[:-5]
    all_ = {**json.loads(read(ROOT, "i18n", name)), **{k: v[code] for k, v in own.items() if code in v}}
    lang[code] = {k: v for k, v in all_.items() if k in used or k in core}
    if code == "en":
        said = set(re.findall(r'tr\("((?:[^"\\]|\\.)+)"', ui)) | set(re.findall(r'data-tr="([^"]+)"', ui))
        missing = {k for k in said if k not in all_}
assert not missing, f"no translation for: {sorted(missing)}"
data["lang"] = lang

shutil.rmtree(GEN, ignore_errors=True)
os.makedirs(GEN)
logos = os.path.join(MAC, "Resources", "logos")
shutil.copytree(logos, os.path.join(GEN, "logos"), ignore=lambda d, names: [n for n in names if not n.endswith(".svg")])
with open(os.path.join(GEN, "data.js"), "w", encoding="utf-8") as f:
    f.write("const DATA = " + json.dumps(data, ensure_ascii=False, separators=(",", ":")) + ";\n")
print(f"{len(brands)} brands · {len(data['types'])} types · {len(data['fields'])} details · {len(lang)} languages, {len(lang['en'])} texts")
