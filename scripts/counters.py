"""The downloads of the app, at the top of the README.

    python3 scripts/counters.py FOLDER

FOLDER holds the `counters` branch: the pictures that the README shows. Needs `gh`.
The views, beside them, are counted by hits.sh.
"""
import os
import re
import subprocess
import sys
from pathlib import Path

REPO = os.environ.get("GH_REPO", "originels/hush")
# What a person installs: not the maps, the checksums or the update file, which the app reads by itself.
APP = re.compile(r"Hush[-.].*\.?(dmg|pkg|zip|exe|deb|rpm)")


def downloads():
    lines = subprocess.run(
        ["gh", "api", f"repos/{REPO}/releases?per_page=100", "--paginate", "--jq",
         ".[] | select(.draft | not) | .tag_name as $t | .assets[] | [$t, .name, .download_count] | @tsv"],
        check=True, capture_output=True, text=True).stdout
    rows = [line.split("\t") for line in lines.splitlines()]
    return sum(int(n) for tag, name, n in rows if re.match(r"v\d", tag) and APP.fullmatch(name))


def picture(label, number):
    """In the shape of the badge of hits.sh, which stands beside it."""
    left, right = round(len(label) * 6.3) + 12, round(len(number) * 7) + 12
    width = left + right
    return f"""<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="20" role="img" aria-label="{label}: {number}">
<clipPath id="r"><rect width="{width}" height="20" rx="3"/></clipPath>
<g clip-path="url(#r)"><path fill="#30363d" d="M0 0h{left}v20H0z"/><path fill="#6e7681" d="M{left} 0h{right}v20H{left}z"/></g>
<g fill="#fff" text-anchor="middle" font-family="Verdana,Geneva,DejaVu Sans,sans-serif" font-size="11">
<text x="{left / 2}" y="14">{label}</text><text x="{left + right / 2}" y="14">{number}</text></g>
</svg>
"""


def main():
    folder = Path(sys.argv[1])
    folder.mkdir(parents=True, exist_ok=True)
    count = downloads()
    (folder / "downloads.svg").write_text(picture("downloads", f"{count:,}"))
    (folder / "downloads-fr.svg").write_text(picture("téléchargements", f"{count:,}".replace(",", "\u202f")))
    print("downloads", count)


main()
