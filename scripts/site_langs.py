#!/usr/bin/env python3
"""Makes the translated pages of the site from the English ones.

Edit docs/index.html and scripts/site_langs.txt, then run: python3 scripts/site_langs.py
The first line of site_langs.txt names the languages, one column each, English first.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOCS = ROOT / "docs"
TABLE = ROOT / "scripts/site_langs.txt"
SITE = "https://originels.github.io/hush/"
NAMES = {"en": "English", "fr": "Français", "es": "Español", "pt-BR": "Português", "ru": "Русский",
         "ar": "العربية", "fa": "فارسی", "zh-Hans": "简体中文", "de": "Deutsch", "tr": "Türkçe"}
RIGHT_TO_LEFT = {"ar", "fa"}
PAGES = ["index.html"]
GLOBE = ('<svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.700" stroke-linecap="round" aria-hidden="true">'
         '<circle cx="12" cy="12" r="9"/><path d="M3 12h18M12 3c-5 5-5 13 0 18M12 3c5 5 5 13 0 18"/></svg>')


def read_table():
    lines = [line for line in TABLE.read_text().splitlines() if line and not line.startswith("#")]
    langs = lines[0].split("|")
    if langs[0] != "en" or any(code not in NAMES for code in langs):
        sys.exit("site_langs.txt: the first line names the languages, en first, from: " + " ".join(NAMES))
    table = []
    for number, line in enumerate(lines[1:], 2):
        cells = line.split("|")
        if len(cells) != len(langs):
            sys.exit(f"site_langs.txt, text {number}: {len(langs)} texts expected, {len(cells)} found")
        table.append(cells)
    # The longest first, so a short text never cuts a longer one.
    return langs, sorted(table, key=lambda cells: -len(cells[0]))


def address(lang, page):
    return SITE + ("" if lang == "en" else lang + "/") + ("" if page == "index.html" else page)


def fill(html, name, inside):
    return re.sub(rf"<!-- {name} -->.*?<!-- /{name} -->", lambda _: f"<!-- {name} -->{inside}<!-- /{name} -->", html, flags=re.S)


def dress(html, langs, lang, page):
    """The links between languages: for search engines in the head, for visitors in the bar."""
    up = "" if lang == "en" else "../"
    target = "" if page == "index.html" else page
    head = f'<link rel="canonical" href="{address(lang, page)}">'
    head += "".join(f'<link rel="alternate" hreflang="{code}" href="{address(code, page)}">' for code in langs)
    head += f'<link rel="alternate" hreflang="x-default" href="{address("en", page)}">'
    if lang == "en":
        # The first visit follows the browser's language. A choice made in the menu always wins.
        others = [code for code in langs if code != "en"]
        head += ('<script>try { const kept = localStorage.getItem("hush-lang"); '
                 f'const known = {others!r}; '
                 'const asked = kept || known.find(code => navigator.language === code || navigator.language.startsWith(code.split("-")[0] + "-") || navigator.language === code.split("-")[0]); '
                 f'if (asked && known.includes(asked)) location.replace(asked + "/{target}" + location.hash); }} catch {{}}</script>')
    links = ""
    for code in langs:
        href = (up + ("" if code == "en" else code + "/") + target) or "./"
        here = ' aria-current="true"' if code == lang else ""
        links += f'<a href="{href}" lang="{code}" hreflang="{code}"{here} onclick="try {{ localStorage.setItem(\'hush-lang\', \'{code}\') }} catch {{}}">{NAMES[code]}</a>'
    menu = f'<details class="lang"><summary class="nav-icon" aria-label="Language" title="Language">{GLOBE}</summary><div>{links}</div></details>'
    return fill(fill(html, "languages", head), "language menu", menu)


def main():
    langs, table = read_table()
    used = set()
    for page in PAGES:
        (DOCS / page).write_text(dress((DOCS / page).read_text(), langs, "en", page))
    for column, lang in enumerate(langs[1:], 1):
        (DOCS / lang).mkdir(exist_ok=True)
        for page in PAGES:
            html = dress((DOCS / page).read_text(), langs, lang, page)
            parts = []

            def keep(text):
                parts.append(text)
                return f"\x00{len(parts) - 1}\x00"

            for cells in table:
                source, text = cells[0], cells[column]
                if source.startswith("="):
                    html, count = re.subn(re.escape(source[1:]), lambda _: keep(text), html)
                else:
                    html, count = re.subn(r'(?<=[>"`])(\s*)' + re.escape(source) + r'(?=\s*[<"`])', lambda m: m[1] + keep(text), html)
                if count:
                    used.add(source)
            html = re.sub("\x00(\\d+)\x00", lambda m: parts[int(m[1])], html)
            direction = ' dir="rtl"' if lang in RIGHT_TO_LEFT else ""
            html = html.replace('<html lang="en">', f'<html lang="{lang}"{direction}>')
            html = re.sub(r'(href|src)="(assets/|site\.css|site\.js|views\.js)', r'\1="../\2', html)
            html = html.replace("<head>", "<head>\n  <!-- Made by scripts/site_langs.py: edit the English page instead. -->", 1)
            (DOCS / lang / page).write_text(html)
    unused = [cells[0] for cells in table if cells[0] not in used]
    if unused:
        sys.exit("Not found in the pages any more: " + " / ".join(unused))
    print(f"{len(PAGES)} page × {len(langs)} languages, {len(table)} texts")


main()
