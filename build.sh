#!/usr/bin/env bash
# Builds build/Leaf.app from the SwiftPM package. Needs only the Xcode Command Line Tools.
#   ./build.sh            build
#   ./build.sh install    build and copy to ~/Applications
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/Leaf"

APP=build/Leaf.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Leaf"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp -R Resources/web "$APP/Contents/Resources/web"
[ -f Resources/Leaf.icns ] && cp Resources/Leaf.icns "$APP/Contents/Resources/Leaf.icns"
codesign --force --sign - "$APP" >/dev/null   # ad-hoc signature so macOS will run it
echo "Built $APP"

if [ "${1:-}" = "install" ]; then
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/Leaf.app"
  cp -R "$APP" "$HOME/Applications/Leaf.app"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$HOME/Applications/Leaf.app"
  echo "Installed to ~/Applications/Leaf.app"
fi
