#!/usr/bin/env bash
# Builds Hush.app: the Rust core as a static library, then the SwiftUI app with swiftc.
#   bash scripts/build_app.sh            → apps/mac/build/Hush.app
#   bash scripts/build_app.sh --install  → also copies it to /Applications
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MAC="$ROOT/apps/mac"
BUILD="$MAC/build"
APP="$BUILD/Hush.app"

# rustup from Homebrew is keg-only
if ! command -v cargo >/dev/null && [[ -x /opt/homebrew/opt/rustup/bin/cargo ]]; then
  export PATH="/opt/homebrew/opt/rustup/bin:$PATH"
fi

echo "→ Rust core"
(cd "$ROOT/core" && MACOSX_DEPLOYMENT_TARGET=15.0 cargo build --release -p hush-ffi --quiet)

echo "→ Swift app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
SWIFT_FILES=()
while IFS= read -r -d '' f; do SWIFT_FILES+=("$f"); done < <(find "$MAC/Sources" -name "*.swift" -print0 | sort -z)
swiftc \
  -O -whole-module-optimization \
  -parse-as-library \
  -target arm64-apple-macos15.0 \
  -swift-version 5 \
  -import-objc-header "$MAC/include/hush_ffi.h" \
  "${SWIFT_FILES[@]}" \
  -L "$ROOT/core/target/release" -lhush_ffi \
  -framework AppKit -framework SwiftUI -framework Foundation -framework UniformTypeIdentifiers \
  -framework Security -framework PDFKit \
  -o "$APP/Contents/MacOS/Hush"

cp "$MAC/Resources/Info.plist" "$APP/Contents/Info.plist"
[[ -f "$MAC/Resources/AppIcon.icns" ]] && cp "$MAC/Resources/AppIcon.icns" "$APP/Contents/Resources/"
cp -R "$MAC/Resources/logos" "$APP/Contents/Resources/"
# the translations (i18n/*.json) as .lproj folders
python3 "$ROOT/scripts/i18n.py" build "$APP/Contents/Resources"
codesign --force --sign - "$APP" >/dev/null
echo "✓ $APP"

if [[ "${1:-}" == "--install" ]]; then
  rm -rf "/Applications/Hush.app"
  cp -R "$APP" /Applications/
  echo "✓ installé dans /Applications"
fi
