#!/usr/bin/env bash
# Signs the files of a release, so that the Hush already installed take it by themselves (core/crates/hush-update).
#   bash scripts/sign_update.sh key           → makes the key, once, in the Keychain of this Mac; prints its public half
#   bash scripts/sign_update.sh VERSION DIR   → writes DIR/update.json and DIR/update.json.sig, to publish with the files
# Without that key no update can be published: keep a copy of it somewhere safe. It must never be on GitHub.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
NAME="Hush: signature of the updates"
sign() { cargo run --quiet --locked --manifest-path "$ROOT/core/Cargo.toml" -p hush-update --example sign -- "$@"; }
secret() { security find-generic-password -s "$NAME" -w 2>/dev/null; }

if [[ "${1:-}" == "key" ]]; then
  if ! secret >/dev/null; then
    # through its standard input: a secret in the arguments can be read by the other programs
    security -i <<<"add-generic-password -a hush -s \"$NAME\" -w $(openssl rand -hex 32)"
  fi
  echo "Public half, to write in KEY (core/crates/hush-update/src/lib.rs):"
  secret | sign public
  exit
fi

VERSION="${1:?version}" DIR="$(cd "${2:?folder of the files}" && pwd)"
secret >/dev/null || { echo "error: no key on this Mac (scripts/sign_update.sh key)" >&2; exit 1; }
grep -qF "\"$(secret | sign public)\"" "$ROOT/core/crates/hush-update/src/lib.rs" || { echo "error: this key is not the one Hush knows (KEY in hush-update)" >&2; exit 1; }
FILES=()
for f in Hush.zip Hush-Windows.exe Hush-Linux-x64.deb Hush-Linux-arm64.deb Hush-Linux-x64.rpm Hush-Linux-arm64.rpm; do
  [[ -f "$DIR/$f" ]] || { echo "error: $f is missing from $DIR" >&2; exit 1; }
  FILES+=("$DIR/$f")
done
secret | sign release "$VERSION" "$DIR" "${FILES[@]}"
echo "✓ $DIR/update.json et update.json.sig"
