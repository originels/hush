#!/usr/bin/env python3
"""Hush's translations: i18n/<language>.json, keyed by the French text as it is written in the code.

    python3 scripts/i18n.py extract        list every text of the Mac app in i18n/keys.txt (needs the Rust core built)
    python3 scripts/i18n.py check          what is missing or out of date in each language
    python3 scripts/i18n.py build DIR      write DIR/<language>.lproj/Localizable.strings, .stringsdict and InfoPlist.strings

A language file maps each French text to its translation. A text with a number that changes the words
("%lld éléments") maps to its plural forms instead, by CLDR category:
    "%lld éléments": {"one": "%lld item", "other": "%lld items"}
A text left out stays in French. French itself only needs those plural forms (i18n/fr.json).
"""
import json
import os
import plistlib
import re
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
I18N = os.path.join(ROOT, "i18n")
MAC = os.path.join(ROOT, "apps", "mac")

# language file → the .lproj macOS looks for
LANGUAGES = {
    "fr": "fr", "en": "en", "es": "es", "pt-BR": "pt-BR", "ru": "ru",
    "ar": "ar", "fa": "fa", "zh-Hans": "zh-Hans", "de": "de", "tr": "tr",
}
# CLDR plural categories each language uses for whole numbers
PLURALS = {
    "fr": ["one", "other"], "en": ["one", "other"], "es": ["one", "other"], "pt-BR": ["one", "other"],
    "de": ["one", "other"], "tr": ["one", "other"], "fa": ["one", "other"], "zh-Hans": ["other"],
    "ru": ["one", "few", "many", "other"], "ar": ["zero", "one", "two", "few", "many", "other"],
}
# texts that are the same in every language
SAME = {"Hush", "Tor", "OK", "https://…", "hush:…", "HUSH-…", "XXXX-XXXX-XXXX-XXXX-XXXX"}
# texts shown in the Finder rather than by the app (InfoPlist.strings)
INFO_PLIST = ["Coffre Hush"]

SPEC = re.compile(r"%(?:(\d+)\$)?(lld|ld|d|@|lf|f)")


def specs(s):
    """The format specifiers of a text, in argument order."""
    out, n = [], 0
    for m in SPEC.finditer(s):
        if m.group(1):
            out.append((int(m.group(1)), m.group(2)))
        else:
            n += 1
            out.append((n, m.group(2)))
    return sorted(set(out))


def needs_translation(k):
    return k not in SAME and re.search(r"[^\W\d_]", SPEC.sub("", k))


def read_keys():
    with open(os.path.join(I18N, "keys.txt"), encoding="utf-8") as f:
        return [l.rstrip("\n").replace("\\n", "\n") for l in f if l.strip()]


def read_lang(code):
    p = os.path.join(I18N, f"{code}.json")
    if not os.path.exists(p):
        return {}
    with open(p, encoding="utf-8") as f:
        return json.load(f)


def extract():
    """Compile the Swift app once with -emit-localized-strings and gather the keys it found."""
    sources = sorted(os.path.join(d, f) for d, _, fs in os.walk(os.path.join(MAC, "Sources")) for f in fs if f.endswith(".swift"))
    keys = set()
    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run([
            "swiftc", "-parse-as-library", "-target", "arm64-apple-macos15.0", "-swift-version", "5",
            "-import-objc-header", os.path.join(MAC, "include", "hush_ffi.h"), *sources,
            "-L", os.path.join(ROOT, "core", "target", "release"), "-lhush_ffi",
            "-framework", "AppKit", "-framework", "SwiftUI", "-framework", "UniformTypeIdentifiers",
            "-framework", "Security", "-framework", "PDFKit",
            "-framework", "WebKit", "-framework", "SceneKit", "-framework", "Network",
            "-emit-localized-strings", "-emit-localized-strings-path", tmp, "-o", os.path.join(tmp, "Hush"),
        ], check=True)
        for f in os.listdir(tmp):
            if f.endswith(".stringsdata"):
                with open(os.path.join(tmp, f), encoding="utf-8") as fh:
                    for table in json.load(fh).get("tables", {}).values():
                        keys.update(e["key"] for e in table)
    with open(os.path.join(I18N, "core.txt"), encoding="utf-8") as f:
        keys.update(l.rstrip("\n") for l in f if l.strip() and not l.startswith("#"))
    keys = sorted(k for k in keys if needs_translation(k))
    with open(os.path.join(I18N, "keys.txt"), "w", encoding="utf-8") as f:
        f.writelines(k.replace("\n", "\\n") + "\n" for k in keys)
    print(f"{len(keys)} texts in i18n/keys.txt")


def check():
    keys = read_keys()
    plural_keys = set(read_lang("fr"))
    ok = True
    for code in LANGUAGES:
        lang = read_lang(code)
        problems = []
        if code != "fr":
            missing = [k for k in keys if k not in lang]
            if missing:
                problems.append(f"{len(missing)} missing, e.g. {missing[0]!r}")
        for k, v in lang.items():
            if k not in keys:
                problems.append(f"no longer used: {k!r}")
                continue
            forms = v if isinstance(v, dict) else {"other": v}
            if k in plural_keys and not isinstance(v, dict) and code != "zh-Hans":
                problems.append(f"needs plural forms: {k!r}")
            for cat, t in forms.items():
                if cat not in PLURALS[code]:
                    problems.append(f"{cat!r} is not a plural form of {code}: {k!r}")
                if specs(t) != specs(k) and not (isinstance(v, dict) and specs(t) == [s for s in specs(k) if s[1] != "lld"]):
                    problems.append(f"placeholders differ: {k!r} → {t!r}")
        print(f"{code:8} {'ok' if not problems else ''}")
        for p in problems[:20]:
            print("    " + p)
        ok = ok and not problems
    return ok


def positional(s):
    """%@ %lld → %1$@ %2$lld, unless the text already numbers them."""
    if re.search(r"%\d+\$", s):
        return s
    n = 0

    def number(m):
        nonlocal n
        n += 1
        return f"%{n}${m.group(2)}"
    return SPEC.sub(number, s)


def build(out):
    keys = set(read_keys())
    for code, lproj in LANGUAGES.items():
        lang = read_lang(code)
        strings, plurals, info = {}, {}, {}
        for k, v in lang.items():
            if k not in keys:
                continue
            if k in INFO_PLIST:
                info[k] = v
            if isinstance(v, dict):
                # the first number of the text decides the plural form
                i = next(n for n, t in specs(k) if t in ("lld", "ld", "d"))
                rule = {"NSStringFormatSpecTypeKey": "NSStringPluralRuleType", "NSStringFormatValueTypeKey": "lld"}
                many_args = len(specs(k)) > 1
                for cat, t in v.items():
                    rule[cat] = positional(t) if many_args else t
                plurals[k] = {"NSStringLocalizedFormatKey": f"%{i}$#@n@" if many_args else "%#@n@", "n": rule}
            else:
                strings[k] = v
        d = os.path.join(out, f"{lproj}.lproj")
        os.makedirs(d, exist_ok=True)
        with open(os.path.join(d, "Localizable.strings"), "wb") as f:
            plistlib.dump(strings, f, fmt=plistlib.FMT_BINARY)
        with open(os.path.join(d, "Localizable.stringsdict"), "wb") as f:
            plistlib.dump(plurals, f, fmt=plistlib.FMT_BINARY)
        if code != "fr":
            name = info.get("Coffre Hush", "Coffre Hush")
            with open(os.path.join(d, "InfoPlist.strings"), "wb") as f:
                plistlib.dump({"Coffre Hush": name, "CFBundleName": "Hush"}, f, fmt=plistlib.FMT_BINARY)


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "check"
    if cmd == "extract":
        extract()
    elif cmd == "check":
        sys.exit(0 if check() else 1)
    elif cmd == "build" and len(sys.argv) == 3:
        build(sys.argv[2])
    else:
        print(__doc__)
        sys.exit(2)
