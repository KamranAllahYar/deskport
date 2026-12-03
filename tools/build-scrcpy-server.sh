#!/usr/bin/env bash
# Builds Deskport's patched scrcpy-server into vendor/scrcpy/scrcpy-server.
#
# It downloads the scrcpy source tag pinned in vendor/SERVER_SOURCE, checks its SHA-256, applies
# patches/scrcpy-server-*.patch, and builds with scrcpy's own server/build_without_gradle.sh.
# Needs a JDK (17+) and the Android SDK (ANDROID_HOME, or ~/Library/Android/sdk) with
# platforms/android-36 and build-tools/36.0.0.
# Usage: tools/build-scrcpy-server.sh
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD

read -r TAG SHA < vendor/SERVER_SOURCE
URL="https://github.com/Genymobile/scrcpy/archive/refs/tags/${TAG}.tar.gz"
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
if [[ ! -d "$ANDROID_HOME/platforms" ]]; then
  echo "error: no Android SDK at $ANDROID_HOME (set ANDROID_HOME)." >&2
  exit 1
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

echo "Downloading $URL"
curl -fL --progress-bar -o "$TMP/src.tar.gz" "$URL"
echo "$SHA  $TMP/src.tar.gz" | shasum -a 256 -c -
tar -xzf "$TMP/src.tar.gz" -C "$TMP"
SRC=$(find "$TMP" -mindepth 1 -maxdepth 1 -type d | head -1)

for p in patches/scrcpy-server-*.patch; do
  echo "Applying $p"
  patch -d "$SRC" -p1 --forward --silent < "$p"
done

mkdir -p "$TMP/build"
(cd "$SRC/server" && BUILD_DIR="$TMP/build" ./build_without_gradle.sh >/dev/null)

mkdir -p vendor/scrcpy
cp "$TMP/build/scrcpy-server" vendor/scrcpy/scrcpy-server
echo "vendor/scrcpy/scrcpy-server is now scrcpy ${TAG} with Deskport's patches."
