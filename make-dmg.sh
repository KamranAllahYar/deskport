#!/usr/bin/env bash
# Builds Deskport.app and packages it as a drag-to-install disk image:
#   build/Deskport-<version>.dmg  →  [Deskport.app]  [Applications →]
#
# Usage: ./make-dmg.sh [--skip-build]
#
# With SIGN_IDENTITY="Developer ID Application: …" the app and the DMG are signed for
# distribution. Notarize the result afterwards:
#   xcrun notarytool submit build/Deskport-<version>.dmg --keychain-profile <profile> --wait
#   xcrun stapler staple build/Deskport-<version>.dmg
set -euo pipefail
cd "$(dirname "$0")"

VERSION=$(sed -nE 's/^VERSION=(.*)$/\1/p' build-app.sh)
APP=build/Deskport.app
DMG=build/Deskport-${VERSION}.dmg
STAGE=build/dmg-staging
# The writable image lives in a neutral temp folder: Finder's .DS_Store records its path in the
# background-picture alias, so building it inside a home folder would leak that path into the DMG.
RW_DIR=$(mktemp -d /tmp/deskport-dmg.XXXXXX)
RW="$RW_DIR/Deskport-rw.dmg"
VOLNAME="Deskport"

[[ "${1:-}" == "--skip-build" ]] || ./build-app.sh
[[ -d "$APP" ]] || { echo "error: $APP not found; run ./build-app.sh" >&2; exit 1; }

# Stage: the app (ditto keeps signatures and permissions) and a link to /Applications.
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/Deskport.app"
ln -s /Applications "$STAGE/Applications"

# Window layout. Must match tools/make-dmg-background.swift.
WIN_W=660; WIN_H=420; ICON_SIZE=128
APP_POS="170, 200"; APPS_POS="490, 200"

# Writable image first, so we can add the background, volume icon and Finder layout.
SIZE_MB=$(( $(du -sm "$STAGE" | cut -f1) + 20 ))
hdiutil create -quiet -volname "$VOLNAME" -srcfolder "$STAGE" -fs HFS+ -format UDRW -size "${SIZE_MB}m" "$RW"

# Finder lays out the window, so the volume must be mounted where Finder sees it, under its real name.
if [[ -e "/Volumes/$VOLNAME" ]]; then
  echo "error: a volume named '$VOLNAME' is already mounted; eject it first (hdiutil detach '/Volumes/$VOLNAME')" >&2
  exit 1
fi
DEVICE=$(hdiutil attach -readwrite -noverify -noautoopen "$RW" | awk '/Apple_HFS/ {print $1}')
MOUNT="/Volumes/$VOLNAME"
cleanup() { hdiutil detach -quiet "$DEVICE" 2>/dev/null || hdiutil detach -quiet -force "$DEVICE" 2>/dev/null || true; }
trap cleanup EXIT

mkdir "$MOUNT/.background"
cp assets/dmg-background.tiff "$MOUNT/.background/background.tiff"
SetFile -a V "$MOUNT/.background"

# Finder writes the window settings into the volume's .DS_Store. The first run asks you to let
# this app control Finder (System Settings › Privacy & Security › Automation).
osascript <<APPLESCRIPT
tell application "Finder"
  tell disk "$VOLNAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set pathbar visible of container window to false
    set sidebar width of container window to 0
    -- bounds include the ~28 pt title bar; the content area is WIN_W × WIN_H
    set the bounds of container window to {200, 120, 200 + $WIN_W, 120 + $WIN_H + 28}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to $ICON_SIZE
    set text size of viewOptions to 13
    set background picture of viewOptions to file ".background:background.tiff"
    set position of item "Deskport.app" of container window to {$APP_POS}
    set position of item "Applications" of container window to {$APPS_POS}
    close
    open
    update without registering applications
    delay 1
    close
  end tell
end tell
APPLESCRIPT

# Wait for Finder to flush .DS_Store, then detach.
for _ in $(seq 1 20); do [[ -f "$MOUNT/.DS_Store" ]] && break; sleep 0.5; done
[[ -f "$MOUNT/.DS_Store" ]] || echo "warning: Finder did not save the window layout" >&2

# Volume icon goes in after the Finder step: opening the volume in Finder clears a custom icon.
if [[ -f assets/Deskport.icns ]]; then
  cp assets/Deskport.icns "$MOUNT/.VolumeIcon.icns"
  SetFile -a C "$MOUNT"                   # the volume has a custom icon
  SetFile -a V "$MOUNT/.VolumeIcon.icns"  # hidden
fi
chmod -Rf go-w "$MOUNT" || true
sync
for _ in 1 2 3 4 5; do hdiutil detach -quiet "$DEVICE" && break; sleep 1; done
trap - EXIT

# Compress (LZFSE; opens on macOS 10.11+) and clean up.
hdiutil convert -quiet "$RW" -format ULFO -o "$DMG"
rm -rf "$RW_DIR" "$STAGE"

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  codesign --force --sign "$SIGN_IDENTITY" --timestamp "$DMG"
fi
hdiutil verify -quiet "$DMG"

echo "Built $(pwd)/$DMG ($(du -h "$DMG" | cut -f1))"
