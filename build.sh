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
  mkdir -p "$HOME/Applications"
  rm -rf "$HOME/Applications/Leaf.app"
  cp -R "$APP" "$HOME/Applications/Leaf.app"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$HOME/Applications/Leaf.app"
  echo "Installed to ~/Applications/Leaf.app"
fi

if [ "$MODE" = "release" ]; then
  VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
  ZIP="build/Leaf-$VERSION.zip"
  rm -f "$ZIP" build/Leaf-universal
  ditto -c -k --keepParent "$APP" "$ZIP"   # keeps the bundle's signature and attributes
  echo "Release archive: $ZIP"
fi
