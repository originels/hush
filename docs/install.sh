#!/usr/bin/env bash
# Installs the latest Hush in /Applications: downloads it from GitHub, checks it, puts it in place.
set -euo pipefail

RELEASE="https://github.com/originels/hush/releases/latest/download"
APP="/Applications/Hush.app"

stop() { echo "error: $1" >&2; exit 1; }

[[ "$(uname -s)" == "Darwin" ]] || stop "this script is for the Mac. For Windows and Linux: https://originels.github.io/hush/#download"
[[ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" == "1" ]] || stop "Hush needs a Mac with Apple silicon."
[[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 15 ]] || stop "Hush needs macOS 15 or later."
# Never closed by force: a project may be open.
if pgrep -xq Hush; then stop "Hush is open. Quit it, then run this again."; fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP" "$APP.new"' EXIT

echo "→ Downloading Hush..."
curl -fL --progress-bar "$RELEASE/Hush.zip" -o "$TMP/Hush.zip" || stop "the download failed."
curl -fsSL "$RELEASE/checksums.txt" -o "$TMP/checksums.txt" || stop "the checksums could not be downloaded."

expected="$(awk '$2 == "Hush.zip" { print $1 }' "$TMP/checksums.txt")"
actual="$(shasum -a 256 "$TMP/Hush.zip" | awk '{ print $1 }')"
[[ -n "$expected" && "$actual" == "$expected" ]] || stop "Hush.zip does not match its SHA-256 checksum."
echo "✓ SHA-256 verified"

ditto -x -k "$TMP/Hush.zip" "$TMP/unpack"
[[ -d "$TMP/unpack/Hush.app" ]] || stop "Hush.app is not in the archive."
# Copied beside the old one first, so a failure never leaves you without Hush.
rm -rf "$APP.new"
ditto "$TMP/unpack/Hush.app" "$APP.new"
xattr -dr com.apple.quarantine "$APP.new" 2>/dev/null || true
if [[ -d "$APP" && ! -w "$APP" ]]; then
  # put there by Hush.pkg, it belongs to the system
  echo "→ Replacing the Hush put there by its installer: macOS asks for your password."
  sudo rm -rf "$APP" || stop "the Hush in Applications could not be replaced."
else
  rm -rf "$APP"
fi
mv "$APP.new" "$APP"

echo "✓ Installed in $APP"
open "$APP"
