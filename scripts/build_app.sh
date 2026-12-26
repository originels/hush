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
# The compiler writes the path of each source file in the app (for its error messages): without the
# folder of whoever builds it, so that a released app doesn't carry their name.
CRATES="${CARGO_HOME:-$HOME/.cargo}"
SEP=$'\x1f'
export CARGO_ENCODED_RUSTFLAGS="--remap-path-prefix=$HOME=~${SEP}--remap-path-prefix=$CRATES=cargo${SEP}--remap-path-prefix=$ROOT=hush"
export CC_SHELL_ESCAPED_FLAGS=1
export CFLAGS="'-ffile-prefix-map=$HOME=~' '-ffile-prefix-map=$CRATES=cargo' '-ffile-prefix-map=$ROOT=hush'"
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
  -file-prefix-map "$ROOT=hush" \
  -import-objc-header "$MAC/include/hush_ffi.h" \
  "${SWIFT_FILES[@]}" \
  -L "$ROOT/core/target/release" -lhush_ffi \
  -framework AppKit -framework SwiftUI -framework Foundation -framework UniformTypeIdentifiers \
  -framework Security -framework PDFKit -framework AVFoundation -framework AVKit \
  -framework WebKit -framework SceneKit -framework Network \
  -Xlinker -S \
  -o "$APP/Contents/MacOS/Hush"

cp "$MAC/Resources/Info.plist" "$APP/Contents/Info.plist"
[[ -f "$MAC/Resources/AppIcon.icns" ]] && cp "$MAC/Resources/AppIcon.icns" "$APP/Contents/Resources/"
cp -R "$MAC/Resources/logos" "$APP/Contents/Resources/"
cp "$ROOT/THIRD_PARTY_LICENSES.txt" "$ROOT/LICENSE" "$APP/Contents/Resources/"
# where the IP addresses are
python3 "$ROOT/scripts/ip.py"
cp "$ROOT/data/hush.ip" "$APP/Contents/Resources/"
# the translations (i18n/*.json) as .lproj folders
python3 "$ROOT/scripts/i18n.py" build "$APP/Contents/Resources"
if grep -rqaF "$HOME/" "$APP"; then
  echo "error: the app contains the path of your home folder ($HOME)" >&2
  exit 1
fi
# made for the tests only: it would send every search to this Mac
if grep -qaF "HUSH_FAKE_API" "$APP/Contents/MacOS/Hush"; then
  echo "error: the app was built with the fake API of the tests" >&2
  exit 1
fi
codesign --force --sign - "$APP" >/dev/null
echo "✓ $APP"

if [[ "${1:-}" == "--install" ]]; then
  rm -rf "/Applications/Hush.app"
  cp -R "$APP" /Applications/
  echo "✓ Installed in /Applications"
fi
