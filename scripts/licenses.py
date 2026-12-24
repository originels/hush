#!/usr/bin/env python3
"""Writes THIRD_PARTY_LICENSES.txt: every Rust library that ends up in Hush, with its licence.

    python3 scripts/licenses.py          write the file (needs cargo, and the libraries already downloaded)
    python3 scripts/licenses.py check    fail if the list no longer matches core/Cargo.lock
"""
import json
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CORE = os.path.join(ROOT, "core")
OUT = os.path.join(ROOT, "THIRD_PARTY_LICENSES.txt")
TARGET = "aarch64-apple-darwin"
LINE = "=" * 78


def cargo(*args):
    return subprocess.run(["cargo", *args], cwd=CORE, check=True, capture_output=True, text=True).stdout


def shipped():
    """(name, version) of the libraries compiled into the app and the command, ours left out."""
    tree = cargo("tree", "--offline", "-p", "hush-ffi", "-p", "hush-cli", "-e", "normal",
                 "--target", TARGET, "--prefix", "none", "--format", "{p}")
    found = {tuple(line.split()[:2]) for line in tree.splitlines() if line.strip()}
    return {(n, v.lstrip("v")) for n, v in found if not n.startswith("hush-")}


def texts(folder):
    """The licence files a library comes with."""
    out = []
    for name in sorted(os.listdir(folder)):
        path = os.path.join(folder, name)
        if re.match(r"(licen[cs]e|copying|notice|unlicense)", name, re.I) and os.path.isfile(path):
            with open(path, encoding="utf-8", errors="replace") as f:
                text = "\n".join(line.rstrip() for line in f.read().strip().splitlines())
            if text:
                out.append(text)
    return out


def write():
    names = shipped()
    meta = json.loads(cargo("metadata", "--offline", "--format-version", "1", "--filter-platform", TARGET))
    packages = sorted((p for p in meta["packages"] if (p["name"], p["version"]) in names),
                      key=lambda p: (p["name"], p["version"]))
    by_text, silent, listed = {}, [], []
    for p in packages:
        label = f"{p['name']} {p['version']}"
        listed.append(f"{label} · {p['license'] or 'see its licence below'} · {p['repository'] or ''}".rstrip(" ·"))
        found = texts(os.path.dirname(p["manifest_path"]))
        if not found:
            silent.append(f"{label} · {p['license']} · {', '.join(re.sub(r' *<[^>]*>', '', a) for a in p['authors'])}".rstrip(" ·"))
        for t in found:
            by_text.setdefault(t, []).append(label)
    parts = [
        "Hush is under the Apache License 2.0 (see LICENSE). It is built with the libraries below, each under\n"
        "its own licence. Where a library offers a choice that includes Apache-2.0 or MIT, Hush uses that one.\n\n"
        "The logos of services and brands in the app belong to their owners. They are there to recognise a\n"
        "service on a card; they are not under Hush's licence, and no brand endorses Hush.\n\n"
        "This file is written by scripts/licenses.py.",
        f"LIBRARIES ({len(listed)})\n\n" + "\n".join(listed),
    ]
    if silent:
        parts.append("LIBRARIES THAT COME WITHOUT A LICENCE FILE (licence and authors as they declare them)\n\n" + "\n".join(silent))
    for text, users in sorted(by_text.items(), key=lambda x: (-len(x[1]), x[1])):
        parts.append("Licence of: " + ", ".join(users) + "\n\n" + text)
    with open(OUT, "w", encoding="utf-8") as f:
        f.write(f"\n\n{LINE}\n\n".join(parts) + "\n")
    print(f"{len(listed)} libraries, {len(by_text)} texts, {len(silent)} without a file")


def check():
    with open(OUT, encoding="utf-8") as f:
        block = f.read().split(LINE)[1]
    have = {tuple(line.split(" · ")[0].rsplit(" ", 1)) for line in block.strip().splitlines()[2:]}
    want = shipped()
    for n, v in sorted(want - have):
        print(f"missing: {n} {v}")
    for n, v in sorted(have - want):
        print(f"no longer used: {n} {v}")
    sys.exit(have != want)


if __name__ == "__main__":
    check() if sys.argv[1:] == ["check"] else write()
