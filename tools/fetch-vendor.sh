#!/usr/bin/env bash
# Downloads the scrcpy release pinned in vendor/VERSION (it includes adb), checks its SHA-256,
# and unpacks the files Deskport bundles into vendor/. Then it builds the patched scrcpy-server
# (tools/build-scrcpy-server.sh), which needs a JDK and the Android SDK.
# Usage: tools/fetch-vendor.sh
set -euo pipefail
cd "$(dirname "$0")/.."

read -r TAG SHA FILE < vendor/VERSION
URL="https://github.com/Genymobile/scrcpy/releases/download/${TAG}/${FILE}"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

echo "Downloading $URL"
curl -fL --progress-bar -o "$TMP/$FILE" "$URL"
echo "$SHA  $TMP/$FILE" | shasum -a 256 -c -

mkdir -p "$TMP/x"
tar -xzf "$TMP/$FILE" -C "$TMP/x"
SRC=$(find "$TMP/x" -mindepth 1 -maxdepth 1 -type d | head -1)

rm -rf vendor/helpers vendor/scrcpy
mkdir -p vendor/helpers vendor/scrcpy vendor/licenses
cp "$SRC/scrcpy" "$SRC/adb" vendor/helpers/
cp "$SRC/scrcpy-server" "$SRC/scrcpy.png" "$SRC/disconnected.png" vendor/scrcpy/
cp "$SRC/LICENSE" vendor/licenses/scrcpy-LICENSE.txt
xattr -cr vendor
echo "vendor/ now holds scrcpy ${TAG} (with adb)."

# Replace the release's scrcpy-server with Deskport's patched build (see patches/).
tools/build-scrcpy-server.sh
