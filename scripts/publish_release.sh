#!/usr/bin/env bash
# Publishes a release of Hush, only if it has every file that the site, install.sh and the updates ask for.
#   bash scripts/publish_release.sh VERSION DIR    → checks DIR, signs the update, then publishes vVERSION (its tag must be on GitHub)
#   bash scripts/publish_release.sh --check vTAG   → checks a release that is already on GitHub
# DIR has the files of scripts/package_release.sh, and those of Windows and Linux renamed as below.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO="originels/hush"
BUILT=(Hush.dmg Hush.pkg Hush.zip Hush-Windows.exe Hush-Linux-x64.deb Hush-Linux-arm64.deb Hush-Linux-x64.rpm Hush-Linux-arm64.rpm)
ALL=("${BUILT[@]}" checksums.txt update.json update.json.sig)

# Reads the names that are there, one per line, and stops if one of ALL, or one the pages link to, is not among them.
complete() {
  local there wanted missing
  there="$(sort -u)"
  wanted="$({ printf '%s\n' "${ALL[@]}"; grep -rhoE 'releases/latest/download/[A-Za-z0-9._-]+' "$ROOT/docs" "$ROOT/README.md" | sed 's|.*/||'; } | sort -u)"
  missing="$(comm -13 <(echo "$there") <(echo "$wanted"))"
  [[ -z "$missing" ]] || { echo "error: missing files:" $missing >&2; exit 1; }
  echo "✓ every file is there"
}

if [[ "${1:-}" == "--check" ]]; then
  names="$(gh release view "${2:?tag}" -R "$REPO" --json assets --jq '.assets[].name')"
  complete <<<"$names"
  exit
fi

VERSION="${1:?version}" DIR="$(cd "${2:?folder of the files}" && pwd)"
cd "$DIR"
for f in "${BUILT[@]}"; do [[ -s "$f" ]] || { echo "error: $f is missing from $DIR" >&2; exit 1; }; done
shasum -a 256 "${BUILT[@]}" > checksums.txt
bash "$ROOT/scripts/sign_update.sh" "$VERSION" "$DIR"
names="$(ls)"
complete <<<"$names"
# A draft until every file is up: nobody sees a release that is half there.
gh release create "v$VERSION" -R "$REPO" --verify-tag --draft --generate-notes --title "Hush $VERSION" "${ALL[@]}"
gh release edit "v$VERSION" -R "$REPO" --draft=false --latest
echo "✓ Hush $VERSION is published"
