#!/bin/bash
# Builds Brighter.app from src/*.swift with the Xcode command-line tools.
#
#   ./build.sh            universal app (Apple Silicon + Intel), ad-hoc signed
#   ./build.sh --dev      same, but keeps the Accessibility grant across rebuilds
#   ./build.sh --release  same as the default, plus dist/Brighter-<version>.zip
set -euo pipefail
cd "$(dirname "$0")"

VERSION=1.0.0
BUNDLE_ID=io.github.abstrekt.brighter
APP=Brighter.app
MODE=${1:-}

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" .build

compile() { # $1 = arch, $2 = SDK path or empty for the default
  local sdk_args=()
  [ -n "$2" ] && sdk_args=(-sdk "$2")
  swiftc -swift-version 5 -O -target "$1-apple-macos13.0" ${sdk_args[@]+"${sdk_args[@]}"} \
    -framework AppKit -framework Metal -framework QuartzCore -framework ApplicationServices \
    src/*.swift -o ".build/Brighter-$1" 2>.build/build.log
}

# The installed compiler can be older than the newest SDK (it can't read it).
# Try the default SDK first, then each installed SDK, newest first.
SDK=""
if ! compile arm64 ""; then
  SDK=none
  for sdk in $(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX[0-9]*.sdk 2>/dev/null | sort -V -r); do
    if compile arm64 "$sdk"; then SDK=$sdk; break; fi
  done
  [ "$SDK" != none ] || { echo "Build failed:"; grep error: .build/build.log | head -20; exit 1; }
fi
compile x86_64 "$SDK" || { echo "Intel build failed:"; grep error: .build/build.log | head -20; exit 1; }
lipo -create .build/Brighter-arm64 .build/Brighter-x86_64 -output "$APP/Contents/MacOS/Brighter"
echo "Built universal binary with ${SDK:-the default SDK}"

[ -f assets/AppIcon.icns ] && cp assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>Brighter</string>
  <key>CFBundleDisplayName</key><string>Brighter</string>
  <key>CFBundleExecutable</key><string>Brighter</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHumanReadableCopyright</key><string>MIT License</string>
</dict>
</plist>
PLIST

if [ "$MODE" = "--dev" ]; then
  # Identifies the app by its bundle ID only, so macOS keeps the Accessibility
  # grant across rebuilds. Any app signed with the same ID would match too, so
  # use this only on your own machine while developing.
  codesign --force --sign - --identifier "$BUNDLE_ID" \
    --requirements "=designated => identifier \"$BUNDLE_ID\"" "$APP"
else
  # Plain ad-hoc signature: the Accessibility grant is pinned to this exact build.
  codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"
fi
echo "Done: $APP"

if [ "$MODE" = "--release" ]; then
  mkdir -p dist
  ZIP="dist/Brighter-$VERSION.zip"
  rm -f "$ZIP"
  ditto -c -k --norsrc --noextattr --noqtn --keepParent "$APP" "$ZIP"
  (cd dist && shasum -a 256 "Brighter-$VERSION.zip" | tee "Brighter-$VERSION.zip.sha256")
fi
