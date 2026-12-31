#!/bin/zsh
# Updates a copy of the built app from a local server, and checks that a changed download is refused.
# Uses build/ (run ./build.sh first) and its own bundle ids. Windows of the copies appear for a few seconds.
# Needs the private update key, see package.sh.
set -euo pipefail
cd "${0:A:h}/.."
app="build/Streamlink to IINA.app"
tools=".build/artifacts/sparkle/Sparkle/bin"
rm -rf build/update-test

# make <folder> <bundle id> <port> <version>
make() {
  mkdir -p "$1"
  ditto "$app" "$1/Test.app"
  local plist="$1/Test.app/Contents/Info.plist"
  plutil -replace CFBundleIdentifier -string "$2" "$plist"
  plutil -replace CFBundleVersion -string "$4" "$plist"
  plutil -replace CFBundleShortVersionString -string "$4" "$plist"
  plutil -replace SUFeedURL -string "http://localhost:$3/appcast.xml" "$plist"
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

# check <name> <port> <expected version>
check() {
  # Not local: the trap runs after the function. Every check has its own subshell.
  dir="$PWD/build/update-test/$1" id="app.streamlink-to-iina.update-test-$1" server= pid=
  local port=$2 version=
  trap 'cleanup' EXIT
  make "$dir/installed" $id $port 1.0.0
  make "$dir/new" $id $port 99.0.0
  mkdir "$dir/feed"
  ditto -c -k --keepParent "$dir/new/Test.app" "$dir/feed/Test.zip"
  "$tools/generate_appcast" --account streamlink-to-iina --maximum-deltas 0 \
    --download-url-prefix "http://localhost:$port/" "$dir/feed" >/dev/null
  if [[ $1 == changed ]]; then
    printf 'X' | dd of="$dir/feed/Test.zip" bs=1 seek=200000 conv=notrunc 2>/dev/null
  fi
  python3 -m http.server $port --bind localhost --directory "$dir/feed" >"$dir/server.log" 2>&1 & server=$!
  sleep 1
  "$dir/installed/Test.app/Contents/MacOS/StreamlinkToIINA" >"$dir/app.log" 2>&1 & pid=$!
  # The update is loaded in the background and installed when the app quits.
  for _ in {1..60}; do grep -q "GET /Test.zip" "$dir/server.log" && break; sleep 0.5; done
  sleep 5
  kill $pid || { echo "FAILED $1: the app quit by itself"; pid=; return 1 }
  wait $pid 2>/dev/null || true; pid=
  for _ in {1..20}; do
    version="$(plutil -extract CFBundleShortVersionString raw "$dir/installed/Test.app/Contents/Info.plist" 2>/dev/null || true)"
    [[ $1 == good && "$version" == "$3" ]] && break
    sleep 0.5
  done
  grep -q "Test.zip" "$dir/server.log" || { echo "$1: the update was not downloaded"; return 1 }
  codesign --verify --deep --strict "$dir/installed/Test.app"
  if [[ "$version" != "$3" ]]; then echo "FAILED $1: version $version instead of $3"; return 1; fi
  echo "ok: $1, version $version"
}

(check good 8931 99.0.0) & good=$!
(check changed 8932 1.0.0) & changed=$!
result=0
wait $good || result=1
wait $changed || result=1
exit $result
