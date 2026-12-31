#!/bin/zsh
# Builds the app and puts the two files of a GitHub release into dist/<version>/: the zip and appcast.xml,
# where installed copies look for updates. Publishes nothing.
# The release must have the tag v<version>, both files, and must not be a draft or a pre-release.
# Signing needs the private update key in the keychain (account "streamlink-to-iina").
set -euo pipefail
cd "${0:A:h}/.."
./build.sh
app="build/Streamlink to IINA.app"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
out="dist/$version"
tools=".build/artifacts/sparkle/Sparkle/bin"
if [[ "$("$tools/generate_keys" --account streamlink-to-iina -p)" != "$(plutil -extract SUPublicEDKey raw "$app/Contents/Info.plist")" ]]; then
  echo "The keychain doesn't hold the private key that belongs to UPDATE_KEY in build.sh." >&2
  exit 1
fi
mkdir -p "$out"
zip="$out/Streamlink-to-IINA-$version.zip"
rm -f "$zip" "$out/appcast.xml"
ditto -c -k --keepParent "$app" "$zip"
"$tools/generate_appcast" --account streamlink-to-iina --maximum-deltas 0 \
  --download-url-prefix "https://github.com/Fogucoco/streamlink-to-iina-gui/releases/download/v$version/" "$out"
grep -q "sparkle:edSignature" "$out/appcast.xml"
shasum -a 256 "$zip"
