#!/usr/bin/env python3
"""Writes THIRD_PARTY_LICENSES.txt: every Rust library that ends up in Hush, with its licence.
One file for the Mac app and the command, one in apps/windows for the Windows app, one beside it for Linux.

    python3 scripts/licenses.py          write the file (needs cargo, and the libraries already downloaded)
    python3 scripts/licenses.py check    fail if a list no longer matches its Cargo.lock
"""
import json
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WINDOWS = os.path.join(ROOT, "apps", "windows")
# where the file goes, the Cargo workspace, what is shipped from it, for which system
APPS = [
    (ROOT, os.path.join(ROOT, "core"), ["hush-ffi", "hush-cli"], "aarch64-apple-darwin"),
    (WINDOWS, WINDOWS, ["hush-windows"], "x86_64-pc-windows-msvc"),
    (os.path.join(WINDOWS, "app", "linux"), WINDOWS, ["hush-windows"], "x86_64-unknown-linux-gnu"),
]
LINE = "=" * 78
# Not a Rust library, but in the Windows app: Microsoft's loader for WebView2, from its SDK.
WEBVIEW2 = """Licence of: Microsoft WebView2 Loader

Copyright (C) Microsoft Corporation. All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are
met:

   * Redistributions of source code must retain the above copyright
notice, this list of conditions and the following disclaimer.
   * Redistributions in binary form must reproduce the above
copyright notice, this list of conditions and the following disclaimer
in the documentation and/or other materials provided with the
distribution.
   * The name of Microsoft Corporation, or the names of its contributors
may not be used to endorse or promote products derived from this
software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE."""


def cargo(folder, *args):
    return subprocess.run(["cargo", *args], cwd=folder, check=True, capture_output=True, text=True).stdout


def shipped(folder, names, target):
    """The libraries compiled into the app and the command, ours left out."""
    tree = cargo(folder, "tree", "--offline", *(x for n in names for x in ("-p", n)), "-e", "normal",
                 "--target", target, "--prefix", "none", "--format", "{p}")
    found = {tuple(line.split()[:2]) for line in tree.splitlines() if line.strip()}
    found = {(n, v.lstrip("v")) for n, v in found if not n.startswith("hush-")}
    # the tree also names a few that only serve on the computer that compiles
    meta = json.loads(cargo(folder, "metadata", "--offline", "--format-version", "1", "--filter-platform", target))
    return sorted((p for p in meta["packages"] if (p["name"], p["version"]) in found), key=lambda p: (p["name"], p["version"]))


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


# The sets of logos that ask for their licence to come along (apps/mac/Resources/logos/README.md says which logo is from where).
LOGOS = '''Licence of the drawings of some logos: web3icons, https://github.com/0xa3k5/web3icons, Copyright (c) 2024 0xa3k5,
and Custom Brand Icons, https://github.com/elax46/custom-brand-icons, Copyright (c) 2026

MIT License

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.'''


# What GeoNames asks for: its name, its licence, and that it was changed.
PLACES = '''Data of the places Hush knows (countries, regions and cities): GeoNames, https://www.geonames.org, under the
Creative Commons Attribution 4.0 licence, https://creativecommons.org/licenses/by/4.0/. Hush keeps a part of it, in
another form (scripts/places.py). Where the names of the countries are written: Natural Earth,
https://www.naturalearthdata.com, public domain.

The streets, which Hush asks for when one wants them, are not in the app: © OpenStreetMap contributors,
https://www.openstreetmap.org/copyright, under the Open Database License, cut from the maps of Protomaps,
https://protomaps.com (core/crates/hush-streets/examples/cut).'''


def write(out, folder, crates, target):
    packages = shipped(folder, crates, target)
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
    if "windows" in target:
        parts.append(WEBVIEW2)
    parts.append(LOGOS)
    parts.append(PLACES)
    for text, users in sorted(by_text.items(), key=lambda x: (-len(x[1]), x[1])):
        parts.append("Licence of: " + ", ".join(users) + "\n\n" + text)
    with open(os.path.join(out, "THIRD_PARTY_LICENSES.txt"), "w", encoding="utf-8") as f:
        f.write(f"\n\n{LINE}\n\n".join(parts) + "\n")
    print(f"{len(listed)} libraries, {len(by_text)} texts, {len(silent)} without a file")


def check(out, folder, crates, target):
    with open(os.path.join(out, "THIRD_PARTY_LICENSES.txt"), encoding="utf-8") as f:
        block = f.read().split(LINE)[1]
    have = {tuple(line.split(" · ")[0].rsplit(" ", 1)) for line in block.strip().splitlines()[2:]}
    want = {(p["name"], p["version"]) for p in shipped(folder, crates, target)}
    for n, v in sorted(want - have):
        print(f"missing: {n} {v}")
    for n, v in sorted(have - want):
        print(f"no longer used: {n} {v}")
    return have == want


if __name__ == "__main__":
    if sys.argv[1:] == ["check"]:
        sys.exit(not all([check(*app) for app in APPS]))
    for app in APPS:
        write(*app)
