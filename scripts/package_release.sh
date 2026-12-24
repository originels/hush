#!/usr/bin/env bash
# Packages the Mac app for a release: Hush.dmg (a styled window to drag Hush into Applications),
# Hush.pkg (an installer, step by step), Hush.zip and checksums.txt, in apps/mac/build/dist.
#   bash scripts/package_release.sh                    → builds Hush.app first (scripts/build_app.sh)
#   bash scripts/package_release.sh --from-app X.app   → packages an app that is already built
#   bash scripts/package_release.sh [--from-app X.app] OUT_DIR
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MAC="$ROOT/apps/mac"
DIST="$MAC/build/dist"
APP="$MAC/build/Hush.app"
FROM_APP=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --from-app) FROM_APP="${2:?missing path after --from-app}"; shift 2 ;;
    *) DIST="$1"; shift ;;
  esac
done

if [[ -n "$FROM_APP" ]]; then
  APP="$FROM_APP"
  echo "→ App déjà construite : $APP"
else
  bash "$ROOT/scripts/build_app.sh"
fi
[[ -d "$APP" ]] || { echo "error: no app at $APP" >&2; exit 1; }

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
rm -rf "$DIST"
mkdir -p "$DIST"

echo "→ Hush.zip"
ditto -c -k --keepParent "$APP" "$DIST/Hush.zip"

bash "$ROOT/scripts/make_pkg.sh" "$APP" "$DIST"

echo "→ Hush.dmg"
STAGING="$DIST/dmg-staging"
mkdir -p "$STAGING/.background"
cp -R "$APP" "$STAGING/Hush.app"
ln -s /Applications "$STAGING/Applications"
# The window that opens with the disk: Hush on the left, Applications on the right,
# a link of the graph between them on black (scripts/dmg/background.tiff, drawn by make_background.swift).
cp "$ROOT/scripts/dmg/background.tiff" "$STAGING/.background/background.tiff"

RW="$DIST/Hush-rw.dmg"
hdiutil create -volname "Hush" -srcfolder "$STAGING" -ov -format UDRW -fs HFS+ "$RW" >/dev/null
MOUNT="$(hdiutil attach -readwrite -noverify -noautoopen "$RW" | awk -F'\t' '/\/Volumes\// { print $NF; exit }')"
VOLUME="$(basename "$MOUNT")"
if ! osascript <<APPLESCRIPT
tell application "Finder"
  tell disk "$VOLUME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 840, 548}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 112
    set text size of viewOptions to 13
    set background picture of viewOptions to file ".background:background.tiff"
    set position of item "Hush.app" of container window to {170, 215}
    set position of item "Applications" of container window to {470, 215}
    update without registering applications
    delay 1
    close
  end tell
end tell
APPLESCRIPT
then
  echo "warning: le Finder n'a pas pu mettre en page la fenêtre ; Hush.dmg s'ouvrira en fenêtre simple" >&2
fi
# The disk shows Hush's icon in the Finder and on the desktop (added after the Finder,
# which drops it when it lays out the window, as hdiutil does from -srcfolder).
if [[ -f "$MAC/Resources/AppIcon.icns" ]] && command -v SetFile >/dev/null; then
  cp "$MAC/Resources/AppIcon.icns" "$MOUNT/.VolumeIcon.icns"
  SetFile -a V "$MOUNT/.VolumeIcon.icns"
  SetFile -a C "$MOUNT"
fi
chmod -Rf go-w "$MOUNT" 2>/dev/null || true
sync
hdiutil detach "$MOUNT" -quiet || hdiutil detach "$MOUNT" -force -quiet
hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -ov -o "$DIST/Hush.dmg" >/dev/null
rm -f "$RW"
rm -rf "$STAGING"

(cd "$DIST" && shasum -a 256 Hush.dmg Hush.pkg Hush.zip > checksums.txt)

echo "✓ Hush $VERSION prêt dans $DIST :"
ls -lh "$DIST"
cat "$DIST/checksums.txt"
