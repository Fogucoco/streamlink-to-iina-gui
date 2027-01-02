#!/bin/zsh
# Updates copies of the built app from a local server: "On Quit" installs the new version, "Skip Version"
# doesn't, and a changed download is refused. Uses build/ (run ./build.sh first), its own bundle ids and a
# key made for the test. The copies answer by themselves and open no windows.
set -euo pipefail
cd "${0:A:h}/.."
app="build/Streamlink to IINA.app"
tools=".build/artifacts/sparkle/Sparkle/bin"
rm -rf build/update-test
mkdir -p build/update-test

cat > build/update-test/key.swift <<'SWIFT'
import CryptoKit
let key = Curve25519.Signing.PrivateKey()
print(key.rawRepresentation.base64EncodedString(), key.publicKey.rawRepresentation.base64EncodedString())
SWIFT
read -r private public <<< "$(swift build/update-test/key.swift)"
echo "$private" > build/update-test/private

# make <folder> <bundle id> <port> <version>
make() {
  mkdir -p "$1"
  ditto "$app" "$1/Test.app"
  local plist="$1/Test.app/Contents/Info.plist"
  plutil -replace CFBundleIdentifier -string "$2" "$plist"
  plutil -replace CFBundleVersion -string "$4" "$plist"
  plutil -replace CFBundleShortVersionString -string "$4" "$plist"
  plutil -replace SUFeedURL -string "http://localhost:$3/appcast.xml" "$plist"
  plutil -replace SUPublicEDKey -string "$public" "$plist"
  plutil -replace NSAppTransportSecurity -json '{"NSAllowsLocalNetworking":true}' "$plist"
  plutil -remove NSServices "$plist"
  codesign --force --sign - --timestamp=none "$1/Test.app" 2>/dev/null
}

cleanup() {
  [[ -z "$pid" ]] || kill $pid 2>/dev/null || true
  [[ -z "$server" ]] || kill $server 2>/dev/null || true
  sleep 1   # the app's helpers may still save settings
  defaults delete $id >/dev/null 2>&1 || true
  rm -f "$HOME/Library/Preferences/$id.plist"
  rm -rf "$HOME/Library/Caches/$id"
}

# check <name> <port> <answer> <expected version>
check() {
  # Not local: the trap runs after the function. Every check has its own subshell.
  dir="$PWD/build/update-test/$1" id="app.streamlink-to-iina.update-test-$1" server= pid=
  local port=$2 version=
  trap 'cleanup' EXIT
  make "$dir/installed" $id $port 1.0.0
  make "$dir/new" $id $port 99.0.0
  mkdir "$dir/feed"
  ditto -c -k --keepParent "$dir/new/Test.app" "$dir/feed/Test.zip"
  echo "- A change" > "$dir/feed/Test.md"
  "$tools/generate_appcast" --ed-key-file build/update-test/private --maximum-deltas 0 --embed-release-notes \
    --download-url-prefix "http://localhost:$port/" "$dir/feed" >/dev/null
  grep -q "A change" "$dir/feed/appcast.xml" || { echo "FAILED $1: no release notes in the feed"; return 1 }
  if [[ $1 == changed ]]; then
    printf 'X' | dd of="$dir/feed/Test.zip" bs=1 seek=200000 conv=notrunc 2>/dev/null
  fi
  python3 -m http.server $port --bind localhost --directory "$dir/feed" >"$dir/server.log" 2>&1 & server=$!
  sleep 1
  STREAMLINK_TO_IINA_UPDATE_TEST=$3 "$dir/installed/Test.app/Contents/MacOS/StreamlinkToIINA" >"$dir/app.log" 2>&1 & pid=$!
  # The app has nothing else to do, so it quits once the update is loaded, skipped or refused.
  for _ in {1..60}; do kill -0 $pid 2>/dev/null || break; sleep 0.5; done
  if kill -0 $pid 2>/dev/null; then echo "FAILED $1: the app did not quit"; return 1; fi
  pid=
  for _ in {1..16}; do
    version="$(plutil -extract CFBundleShortVersionString raw "$dir/installed/Test.app/Contents/Info.plist" 2>/dev/null || true)"
    [[ $1 == quit && "$version" == "$4" ]] && break
    sleep 0.5
  done
  grep -q "appcast.xml" "$dir/server.log" || { echo "FAILED $1: the app did not look for updates"; return 1 }
  if [[ $3 == quit ]]; then
    grep -q "GET /Test.zip" "$dir/server.log" || { echo "FAILED $1: the update was not loaded"; return 1 }
  fi
  codesign --verify --deep --strict "$dir/installed/Test.app"
  if [[ "$version" != "$4" ]]; then echo "FAILED $1: version $version instead of $4"; return 1; fi
  echo "ok: $1, version $version"
}

(check quit 8931 quit 99.0.0) & quit=$!
(check changed 8932 quit 1.0.0) & changed=$!
(check skip 8933 skip 1.0.0) & skip=$!
result=0
for job in $quit $changed $skip; do wait $job || result=1; done
exit $result
