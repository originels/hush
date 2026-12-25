"""Brings the files of originels/hush-streets here, to be run once: python3 move.py <countries, or nothing for all> <which machine> <of how many>
and, after them all, « python3 move.py <countries> lists », which checks every file and writes the lists Hush reads."""

import json
import re
import subprocess
import sys
import urllib.request
from hashlib import sha256
from pathlib import Path

FROM, HERE = "originels/hush-streets", "originels/hush"
RELEASES = {"streets": "map-streets-20261224", "buildings": "map-buildings-20261224", "addresses": "map-addresses-20261216"}
LISTS = {"streets": "zones", "buildings": "buildings", "addresses": "addresses"}
OUT = Path("out")


def gh(*what):
    return subprocess.run(["gh", *what], check=True, capture_output=True, text=True).stdout


def assets(repo, release):
    n = gh("api", f"repos/{repo}/releases/tags/{release}", "--jq", ".id").strip()
    lines = gh("api", "--paginate", f"repos/{repo}/releases/{n}/assets?per_page=100", "--jq", '.[] | select(.state == "uploaded") | "\\(.name) \\(.size) \\(.digest)"')
    return {name: (int(size), digest) for name, size, digest in map(str.split, lines.splitlines())}


def renamed(name):
    """« pt-buildings-20261224/15-12 »: what it is, and its new name."""
    country, what, date, file = re.fullmatch(r"([a-z]{2})(?:-(buildings|addresses))?-(\d{8})/(\d+-\d+)", name).groups()
    what = what or "streets"
    assert RELEASES[what].endswith(date), name
    return what, f"{country}-{file}"


def main():
    only = sys.argv[1].replace(",", " ").split()
    lines = gh("api", "--paginate", f"repos/{FROM}/releases?per_page=100", "--jq", '.[] | .tag_name as $t | .assets[] | "\\($t)/\\(.name) \\(.size) \\(.digest)"')
    there = {}
    for name, size, digest in map(str.split, lines.splitlines()):
        if name.startswith("zones/") or only and name[:2] not in only:
            continue
        what, new = renamed(name.removesuffix(".streets"))
        there[what, new] = name, int(size), digest
    here = {what: assets(HERE, release) for what, release in RELEASES.items()}
    missing = {k: v for k, v in there.items() if here[k[0]].get(k[1] + ".streets") != v[1:]}
    print(f"{len(there)} files, {len(missing)} to bring")
    if sys.argv[2] == "lists":
        assert there and not missing, sorted(missing)[:20]
        OUT.mkdir(exist_ok=True)
        for what, name in LISTS.items():
            with urllib.request.urlopen(f"https://github.com/{FROM}/releases/download/zones/{name}.json") as a:
                old = json.load(a)
            zones = {}
            for file, z in old["zones"].items():
                if only and file[:2] not in only:
                    continue
                kind, new = renamed(file)
                assert kind == what and (what, new) in there, file
                zones[f"{RELEASES[what]}/{new}"] = z
            assert len(zones) == sum(k[0] == what for k in there), what
            (OUT / f"{name}.json").write_text(json.dumps({"date": old["date"], "zones": dict(sorted(zones.items()))}, separators=(",", ":")))
            print(name, len(zones), "files", sum(map(len, zones.values())), "zones")
        return
    machine, machines = int(sys.argv[2]), int(sys.argv[3])
    # each machine has as much to bring
    share = [[0, n, []] for n in range(machines)]
    for k, v in sorted(there.items(), key=lambda f: (-f[1][1], f[0])):
        least = min(share, key=lambda s: s[:2])
        least[0] += v[1] + 10_000_000
        least[2].append(k)
    for what, release in RELEASES.items():
        mine = [k for k in share[machine][2] if k[0] == what and k in missing]
        while mine:
            some, size = [], 0
            while mine and len(some) < 15 and (not some or size + there[mine[0]][1] < 3 << 30):
                size += there[mine[0]][1]
                some.append(mine.pop(0))
            OUT.mkdir(exist_ok=True)
            files = []
            for k in some:
                old, long, digest = there[k]
                to = OUT / f"{k[1]}.streets"
                subprocess.run(["curl", "-fsSL", "--retry", "5", "--retry-all-errors", "-o", to, f"https://github.com/{FROM}/releases/download/{old}"], check=True)
                with to.open("rb") as f:
                    h = sha256()
                    while b := f.read(1 << 20):
                        h.update(b)
                assert to.stat().st_size == long and f"sha256:{h.hexdigest()}" == digest, old
                files.append(to)
            subprocess.run(["./upload.sh", release, *files], check=True)
            for f in files:
                f.unlink()
            print(f"{release}: {len(files)} files, {size >> 20} MB, {len(mine)} left", flush=True)


main()
