#!/usr/bin/env python3
"""Copies the app's logos to the site, for the band under the globe: python3 scripts/site_logos.py

The Mac app stays the only place where they are kept (Brands.swift and Resources/logos).
"""
import json
import re
import shutil
from itertools import zip_longest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MAC = ROOT / "apps/mac"
OUT = ROOT / "docs/assets/logos"

families = (MAC / "Sources/DesignSystem/Brands.swift").read_text().split("BrandFamily(id:")[1:]
lists = [re.findall(r'\("([^"]+)", "([a-z0-9]+)"\)', family) for family in families]
# one of each family in turn: the best known come first, and neighbours differ
brands = [brand for row in zip_longest(*lists) for brand in row if brand]
assert len(brands) > 300, f"{len(brands)} logos found: Brands.swift has changed"

shutil.rmtree(OUT, ignore_errors=True)
OUT.mkdir(parents=True)
for _, logo in brands:
    shutil.copy(MAC / f"Resources/logos/{logo}.svg", OUT)
(OUT / "list.json").write_text(json.dumps(brands, ensure_ascii=False, separators=(",", ":")) + "\n")
print(f"{len(brands)} logos")
