"""What each machine has to cut.

    python3 plan.py <what> <date> <countries, or nothing for all> <how many machines>            the countries, one for each line
    python3 plan.py <what> <date> <countries, or nothing for all> <how many machines> <which>    the files of one of them

« what » is streets, buildings or addresses.

zones.txt has a line for each zone: its country, the zone (a tile of zoom 8) and how long it takes to cut. The zones that are
near each other, by tiles of zoom 5, go in one file. The files are spread so that each machine has as much to do.
"""

import collections
import sys

what, date, only, machines = sys.argv[1], sys.argv[2], sys.argv[3].replace(",", " ").split(), int(sys.argv[4])
release = f"map-{what}-{date}"
files, long = collections.defaultdict(list), collections.Counter()
for line in open("zones.txt"):
    country, zone, takes = line.split()
    if only and country not in only:
        continue
    x, y = map(int, zone.split("-"))
    name = f"{release}/{country}-{x >> 3}-{y >> 3}"
    files[name].append(zone)
    long[name] += int(takes)
if len(sys.argv) == 5:
    print("\n".join(sorted({name.split("/")[1].split("-")[0] for name in files})))
else:
    work = [(0, n, []) for n in range(machines)]
    for name, takes in sorted(long.items(), key=lambda f: (-f[1], f[0])):
        busy, n, mine = min(work, key=lambda w: w[:2])
        work[n] = (busy + takes, n, mine + [name])
    for name in sorted(work[int(sys.argv[5])][2]):
        print(name, *files[name])
