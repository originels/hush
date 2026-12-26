#!/usr/bin/env python3
"""Puts data/hush.ip in place: where the IP addresses are, which goes in every app. It is too heavy for this repository, so
it comes from a release of the project, and only this very file is taken.

    python3 scripts/ip.py          take the file, unless it is there already
    python3 scripts/ip.py <file>   the checksum of a new one, to write below

A new one, once a month at most: the two lists of https://db-ip.com (City Lite and ASN Lite, CC BY 4.0), then
core/crates/hush-ip/examples/make.rs. It goes in a release of its own, « ip-<year>-<month> », never the latest one.
"""
import hashlib
import os
import sys
import urllib.request

RELEASE = "ip-2026-12"
SHA256 = "9324a05eaf7afe74b1c5f84e49c711d585e3df154108532bc27af4116f0a2fd9"
SOURCE = f"https://github.com/originels/hush/releases/download/{RELEASE}/hush.ip"
FILE = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "data", "hush.ip")


def said(path):
    with open(path, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def main():
    if len(sys.argv) > 1:
        return print(said(sys.argv[1]))
    if os.path.exists(FILE) and said(FILE) == SHA256:
        return print(f"{RELEASE}: already there")
    os.makedirs(os.path.dirname(FILE), exist_ok=True)
    part = FILE + ".part"
    try:
        with urllib.request.urlopen(SOURCE, timeout=60) as r, open(part, "wb") as f:
            while b := r.read(1 << 20):
                f.write(b)
    except OSError as e:
        sys.exit(f"error: {SOURCE}: {e}")
    if said(part) != SHA256:
        os.remove(part)
        sys.exit(f"error: {SOURCE} is not the file that was expected")
    os.replace(part, FILE)
    print(f"{RELEASE}: taken")


if __name__ == "__main__":
    main()
