#!/usr/bin/env bash
# Makes Hush.pkg from a built app: the macOS Installer puts Hush in Applications, step by step, like the
# installer of the Windows app. macOS shows its steps in the language of the system.
#   bash scripts/make_pkg.sh Hush.app OUT_DIR
set -euo pipefail

APP="${1:?missing path of the app}"
OUT="${2:?missing output folder}"
[[ -d "$APP" ]] || { echo "error: no app at $APP" >&2; exit 1; }
codesign --verify --deep --strict "$APP"

INFO="$APP/Contents/Info.plist"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INFO")"
ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$INFO")"
LEAST="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$INFO")"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/root" "$OUT"
ditto --noextattr --noqtn "$APP" "$WORK/root/Hush.app"

# Not relocatable: otherwise macOS would replace any other Hush.app it finds instead of the one in Applications.
pkgbuild --analyze --root "$WORK/root" "$WORK/parts.plist" >/dev/null
/usr/libexec/PlistBuddy -c 'Set :0:BundleIsRelocatable false' "$WORK/parts.plist"
# The app belongs to whoever installs it, as when it is dragged into Applications: else it could not update itself.
mkdir "$WORK/scripts"
cat > "$WORK/scripts/postinstall" <<'SH'
#!/bin/sh
who="$(/usr/bin/stat -f %Su /dev/console)"
[ -z "$who" ] || [ "$who" = root ] || /usr/sbin/chown -R "$who" "$2/Hush.app"
exit 0
SH
chmod +x "$WORK/scripts/postinstall"
pkgbuild --root "$WORK/root" --scripts "$WORK/scripts" --component-plist "$WORK/parts.plist" --identifier "$ID.pkg" --version "$VERSION" \
  --install-location /Applications "$WORK/app.pkg" >/dev/null

# Asks to close Hush when it is open, and refuses a Mac it cannot run on.
cat > "$WORK/distribution.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
  <title>Hush</title>
  <options customize="never" require-scripts="false" hostArchitectures="arm64"/>
  <domains enable_anywhere="false" enable_currentUserHome="false" enable_localSystem="true"/>
  <allowed-os-versions><os-version min="$LEAST"/></allowed-os-versions>
  <choices-outline><line choice="hush"/></choices-outline>
  <choice id="hush" title="Hush" visible="false"><pkg-ref id="$ID.pkg"/></choice>
  <pkg-ref id="$ID.pkg" version="$VERSION">app.pkg<must-close><app id="$ID"/></must-close></pkg-ref>
</installer-gui-script>
XML
productbuild --distribution "$WORK/distribution.xml" --package-path "$WORK" "$OUT/Hush.pkg" >/dev/null
echo "✓ Hush.pkg $VERSION : $OUT/Hush.pkg"
