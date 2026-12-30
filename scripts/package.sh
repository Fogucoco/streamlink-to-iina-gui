#!/bin/zsh
# Builds the app and packs it into dist/ for GitHub Releases. Publishes nothing.
set -euo pipefail
cd "${0:A:h}/.."
./build.sh
app="build/Streamlink to IINA.app"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
mkdir -p dist
zip="dist/Streamlink-to-IINA-$version.zip"
rm -f "$zip"
ditto -c -k --keepParent "$app" "$zip"
shasum -a 256 "$zip"
