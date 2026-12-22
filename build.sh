#!/usr/bin/env bash
# Builds build/Leaf.app from the SwiftPM package. Needs only the Xcode Command Line Tools.
#   ./build.sh            build for this Mac
#   ./build.sh install    build and copy to ~/Applications
#   ./build.sh release    universal build (Apple silicon + Intel), zipped as build/Leaf-<version>.zip
set -euo pipefail
cd "$(dirname "$0")"

APP=build/Leaf.app
MODE="${1:-}"

if [ "$MODE" = "release" ]; then
  # Build each architecture separately and merge them with lipo; a single multi-arch
  # SwiftPM build would need the full Xcode app.
  swift build -c release --triple arm64-apple-macosx15.0
  swift build -c release --triple x86_64-apple-macosx15.0
  mkdir -p build
  lipo -create -output build/Leaf-universal \
    .build/arm64-apple-macosx/release/Leaf \
    .build/x86_64-apple-macosx/release/Leaf
  BIN=build/Leaf-universal
else
  swift build -c release
  BIN="$(swift build -c release --show-bin-path)/Leaf"
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Leaf"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp -R Resources/web "$APP/Contents/Resources/web"
[ -f Resources/Leaf.icns ] && cp Resources/Leaf.icns "$APP/Contents/Resources/Leaf.icns"
codesign --force --sign - "$APP" >/dev/null   # ad-hoc signature so macOS will run it
echo "Built $APP"

if [ "$MODE" = "install" ]; then
  # Leaf may be waiting in the background (Stay Ready); quit it so the new version is used.
  # It asks about unsaved changes; if it's still running after that, leave everything alone.
  RUNNING="$HOME/Applications/Leaf.app/Contents/MacOS/Leaf"
  if pgrep -f "$RUNNING" >/dev/null; then
    osascript -e 'tell application id "local.leaf.reader" to quit' >/dev/null 2>&1 || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -f "$RUNNING" >/dev/null || break; sleep 0.5; done
    if pgrep -f "$RUNNING" >/dev/null; then echo "Leaf is still running; quit it and try again." >&2; exit 1; fi
  fi
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/Leaf.app"
  cp -R "$APP" "$HOME/Applications/Leaf.app"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$HOME/Applications/Leaf.app"
  echo "Installed to ~/Applications/Leaf.app"
  # Background mode on: start waiting again, without a window or taking focus.
  if [ "$(defaults read local.leaf.reader StayReady 2>/dev/null)" = 1 ]; then
    open -g "$HOME/Applications/Leaf.app" --args --standby
  fi
fi

if [ "$MODE" = "release" ]; then
  VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
  ZIP="build/Leaf-$VERSION.zip"
  rm -f "$ZIP" build/Leaf-universal
  ditto -c -k --keepParent "$APP" "$ZIP"   # keeps the bundle's signature and attributes
  echo "Release archive: $ZIP"
fi
