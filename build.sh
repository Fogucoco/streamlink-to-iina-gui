#!/bin/zsh
# Builds build/Streamlink to IINA.app for Apple silicon and Intel, signed ad hoc.
#   ./build.sh            build only
#   ./build.sh --install  also copy it to ~/Applications and refresh the Services menu
set -euo pipefail

APP_NAME="Streamlink to IINA"
EXEC_NAME="StreamlinkToIINA"
BUNDLE_ID="app.streamlink-to-iina"
VERSION="1.0.0"
MIN_MACOS="13.0"

cd "${0:A:h}"
APP="build/$APP_NAME.app"
BUILD=(swift build -c release --arch arm64 --arch x86_64 --product "$EXEC_NAME")

install=0
case "${1:-}" in
  "") ;;
  --install) install=1 ;;
  *) echo "unknown option: $1" >&2; exit 2 ;;
esac

"${BUILD[@]}"
bin="$("${BUILD[@]}" --show-bin-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$bin/$EXEC_NAME" "$APP/Contents/MacOS/"
cp -R Resources/ "$APP/Contents/Resources/"
cp LICENSE "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleExecutable</key><string>$EXEC_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>ru</string></array>
  <key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSSupportsAutomaticTermination</key><false/>
  <key>NSSupportsSuddenTermination</key><false/>
  <key>NSAppleEventsUsageDescription</key><string>$APP_NAME reads the address of the current browser tab to play its stream.</string>
  <key>NSServices</key>
  <array>
    <dict>
      <key>NSMenuItem</key><dict><key>default</key><string>$APP_NAME</string></dict>
      <key>NSMessage</key><string>streamlinkToIINA</string>
      <key>NSPortName</key><string>$APP_NAME</string>
      <key>NSRequiredContext</key><dict/>
    </dict>
  </array>
</dict>
</plist>
PLIST
plutil -lint -s "$APP/Contents/Info.plist"

rm -rf build/AppIcon.iconset
"$APP/Contents/MacOS/$EXEC_NAME" --render-iconset build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf build/AppIcon.iconset

codesign --force --sign - --timestamp=none "$APP"
codesign --verify --strict "$APP"
echo "Built: $APP ($(lipo -archs "$APP/Contents/MacOS/$EXEC_NAME"))"

(( install )) || exit 0

target="$HOME/Applications/$APP_NAME.app"
if pgrep -x "$EXEC_NAME" >/dev/null; then
  echo "$APP_NAME is running. Close its windows and players, then run this again." >&2
  exit 1
fi
mkdir -p "$HOME/Applications"
if [[ -e "$target" ]]; then
  rm -rf build/previous.app
  mv "$target" build/previous.app
fi
ditto "$APP" "$target"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$target"
/System/Library/CoreServices/pbs -update || true
echo "Installed: $target"
