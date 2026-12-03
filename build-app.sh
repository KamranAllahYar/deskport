#!/usr/bin/env bash
# Builds Deskport.app (release) into ./build.
#
# Usage: ./build-app.sh [--open]
#
# Signing: ad-hoc by default (runs on this Mac). To sign for distribution, set
#   SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
# which also enables the hardened runtime and a secure timestamp, as notarization requires.
set -euo pipefail
cd "$(dirname "$0")"

APP=build/Deskport.app
VERSION=0.5.0
IDENTITY="${SIGN_IDENTITY:--}"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/Deskport"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Deskport"
# Drop debug-map entries and local symbols: they hold absolute build paths (and so the builder's user name).
strip -S -x "$APP/Contents/MacOS/Deskport"

# Bundled tools (see vendor/VERSION): executables go in Contents/Helpers, data in Resources.
if [[ ! -d vendor/helpers ]]; then
  echo "note: vendor/helpers is missing, so the app will use system adb/scrcpy. Run tools/fetch-vendor.sh to bundle them." >&2
fi
if [[ -d vendor/helpers ]]; then
  mkdir -p "$APP/Contents/Helpers"
  cp vendor/helpers/* "$APP/Contents/Helpers/"
  chmod +x "$APP/Contents/Helpers/"*
fi
if [[ -d vendor/scrcpy ]]; then cp -R vendor/scrcpy "$APP/Contents/Resources/scrcpy"; fi
# App windows use Deskport's icon (scrcpy reads scrcpy.png and disconnected.png from SCRCPY_ICON_DIR).
mkdir -p "$APP/Contents/Resources/window-icon"
sips -s format png -Z 256 assets/Deskport.icns --out "$APP/Contents/Resources/window-icon/scrcpy.png" >/dev/null
if [[ -f vendor/scrcpy/disconnected.png ]]; then cp vendor/scrcpy/disconnected.png "$APP/Contents/Resources/window-icon/"; fi
if [[ -d vendor/licenses ]]; then cp -R vendor/licenses "$APP/Contents/Resources/licenses"; fi
[[ -f THIRD_PARTY_NOTICES.md ]] && cp THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"
[[ -f assets/Deskport.icns ]] && cp assets/Deskport.icns "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Deskport</string>
  <key>CFBundleDisplayName</key><string>Deskport</string>
  <key>CFBundleIdentifier</key><string>app.deskport.mac</string>
  <key>CFBundleExecutable</key><string>Deskport</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>Deskport</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>6</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSLocalNetworkUsageDescription</key>
  <string>Deskport connects to your Android phone over your local Wi-Fi network.</string>
  <key>NSBonjourServices</key>
  <array><string>_adb-tls-connect._tcp</string><string>_adb-tls-pairing._tcp</string></array>
</dict>
</plist>
PLIST

# Sign inside-out: helpers first, then the app (no --deep, which Apple discourages).
SIGN_ARGS=(--force --sign "$IDENTITY")
if [[ "$IDENTITY" != "-" ]]; then SIGN_ARGS+=(--options runtime --timestamp); fi
if [[ -d "$APP/Contents/Helpers" ]]; then
  for tool in "$APP/Contents/Helpers/"*; do codesign "${SIGN_ARGS[@]}" "$tool"; done
fi
codesign "${SIGN_ARGS[@]}" "$APP"
codesign --verify --strict "$APP"

echo "Built $(pwd)/$APP ($(du -sh "$APP" | cut -f1), signed: ${IDENTITY/-/ad-hoc})"
[[ "${1:-}" == "--open" ]] && open "$APP"
exit 0
