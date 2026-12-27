"""The two counters at the top of the README: downloads of the app, and views of the project on GitHub.

    python3 scripts/counters.py FOLDER

FOLDER holds the `counters` branch: views.json, which keeps the views of each day because GitHub forgets them
after 14 days, and the pictures that the README shows. Needs `gh`. The views need a token that can read the
traffic, in TRAFFIC_TOKEN; without it, they stay as they were.
"""
import json
import os
import re
import subprocess
import sys
from pathlib import Path

REPO = os.environ.get("GH_REPO", "originels/hush")
# What a person installs: not the maps, the checksums or the update file, which the app reads by itself.
APP = re.compile(r"Hush[-.].*\.?(dmg|pkg|zip|exe|deb|rpm)")


def ask(path, *more, token=None):
    env = {**os.environ, "GH_TOKEN": token} if token else None
    return subprocess.run(["gh", "api", path, *more], env=env, check=True, capture_output=True, text=True).stdout


def downloads():
    lines = ask(f"repos/{REPO}/releases?per_page=100", "--paginate", "--jq",
                ".[] | select(.draft | not) | .tag_name as $t | .assets[] | [$t, .name, .download_count] | @tsv")
    rows = [line.split("\t") for line in lines.splitlines()]
    return sum(int(n) for tag, name, n in rows if re.match(r"v\d", tag) and APP.fullmatch(name))


def views(file):
    days = json.loads(file.read_text()) if file.exists() else {}
    token = os.environ.get("TRAFFIC_TOKEN")
    if token or "GITHUB_ACTIONS" not in os.environ:
        try:
            for day in json.loads(ask(f"repos/{REPO}/traffic/views", token=token))["views"]:
                date = day["timestamp"][:10]
                days[date] = max(day["count"], days.get(date, 0))
        except subprocess.CalledProcessError as error:
            print(f"::warning::The views could not be read, the last ones stay: {error.stderr.strip()}")
    else:
        print("::warning::No TRAFFIC_TOKEN: the views stay as they were")
    file.write_text(json.dumps(dict(sorted(days.items())), indent=1) + "\n")
    return sum(days.values())


def picture(label, number):
    left, right = round(len(label) * 6.7) + 20, round(len(number) * 7.4) + 20
    width = left + right
    font = "font-family=\"-apple-system,'Segoe UI',Helvetica,Arial,sans-serif\" font-size=\"12\" text-anchor=\"middle\""
    return f"""<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="26" role="img" aria-label="{label}: {number}">
<rect x=".5" y=".5" width="{width - 1}" height="25" rx="7" fill="#0b0b0b" stroke="#3a3a3a"/>
<path d="M{left} 1v24" stroke="#3a3a3a"/>
<g {font}><text x="{left / 2}" y="17" fill="#a3a3a3">{label}</text>
<text x="{left + right / 2}" y="17" fill="#fff" font-weight="600">{number}</text></g>
</svg>
"""


def main():
    folder = Path(sys.argv[1])
    folder.mkdir(parents=True, exist_ok=True)
    for name, english, french, count in (("downloads", "Downloads", "Téléchargements", downloads()),
                                         ("views", "GitHub views", "Vues sur GitHub", views(folder / "views.json"))):
        (folder / f"{name}.svg").write_text(picture(english, f"{count:,}"))
        (folder / f"{name}-fr.svg").write_text(picture(french, f"{count:,}".replace(",", "\u202f")))
        print(name, count)


main()
