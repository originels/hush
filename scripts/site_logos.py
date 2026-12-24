#!/usr/bin/env python3
"""Copies the app's logos to the site, for the band under the globe: python3 scripts/site_logos.py

The Mac app stays the only place where they are kept (Brands.swift and Resources/logos).
"""
import json
import re
import shutil
import sys
from itertools import zip_longest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MAC = ROOT / "apps/mac"
OUT = ROOT / "docs/assets/logos"

families = (MAC / "Sources/DesignSystem/Brands.swift").read_text().split("BrandFamily(id:")[1:]
money = ("crypto", "wallets")
lists = {family.split('"')[1]: re.findall(r'\("([^"]+)", "([a-z0-9]+)"\)', family) for family in families}


def in_turn(some):
    """One of each family in turn: the best known come first, and neighbours differ."""
    return [brand for row in zip_longest(*some) for brand in row if brand]


# the coins and wallets are many: spread evenly among the others, they do not all come at the end
others = in_turn(brands for name, brands in lists.items() if name not in money)
coins = in_turn(lists[name] for name in money)
brands = [brand for _, brand in sorted(
    ((i + 0.5) / len(some), brand) for some in (others, coins) for i, brand in enumerate(some))]
assert len(brands) > 300, f"{len(brands)} logos found: Brands.swift has changed"

shutil.rmtree(OUT, ignore_errors=True)
OUT.mkdir(parents=True)
for _, logo in brands:
    shutil.copy(MAC / f"Resources/logos/{logo}.svg", OUT)
# the licence some of these drawings ask to come along
sys.dont_write_bytecode = True
from licenses import LOGOS  # noqa: E402
(OUT / "LICENSE.txt").write_text(LOGOS + "\n")
(OUT / "list.json").write_text(json.dumps(brands, ensure_ascii=False, separators=(",", ":")) + "\n")
print(f"{len(brands)} logos")
