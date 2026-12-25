"""Puts what the machines made in the list Hush reads: python3 merge.py <the list so far> <those of the machines>…"""

import json
import sys

try:
    with open(sys.argv[1]) as f:
        old = json.load(f)["zones"]
except FileNotFoundError:
    old = {}
new, date = {}, ""
for path in sys.argv[2:]:
    with open(path) as f:
        made = json.load(f)
    new.update(made["zones"])
    date = max(date, made["date"])
# a zone is in one file only, the last made
again = {(z[0], z[1]) for l in new.values() for z in l}
for name, zones in old.items():
    kept = [z for z in zones if (z[0], z[1]) not in again]
    if kept and name not in new:
        new[name] = kept
with open(sys.argv[1], "w") as f:
    json.dump({"date": date, "zones": dict(sorted(new.items()))}, f, separators=(",", ":"))
print(f"{sum(map(len, new.values()))} zones in {len(new)} files")
