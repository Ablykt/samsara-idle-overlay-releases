#!/usr/bin/env bash
# Builds "Samsara Idle Overlay.app" for Apple Silicon and packages it as a zip and a dmg.
# Run on macOS with Xcode command line tools: mac/scripts/build-app.sh [version] [build-number]
# The build number is what the in-app updater compares, so each published build needs a higher one.
set -euo pipefail

VERSION="${1:-1.0.0}"
BUILD="${2:-0}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/dist"
APP_NAME="Samsara Idle Overlay"
APP="$OUT/$APP_NAME.app"

cd "$ROOT"
swift build -c release --arch arm64 --product SamsaraIdleOverlay
BIN="$(swift build -c release --arch arm64 --show-bin-path)/SamsaraIdleOverlay"

rm -rf "$OUT"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/SamsaraIdleOverlay"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>com.ablykt.samsara-idle-overlay</string>
  <key>CFBundleExecutable</key><string>SamsaraIdleOverlay</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSHumanReadableCopyright</key><string>Samsara Idle Overlay</string>
</dict>
</plist>
PLIST

# Ad-hoc signature: required to run on Apple Silicon. Not notarized.
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --verbose "$APP"
lipo -archs "$APP/Contents/MacOS/SamsaraIdleOverlay"

ZIP="$OUT/SamsaraIdleOverlay-macOS-arm64.zip"
DMG="$OUT/SamsaraIdleOverlay-macOS-arm64.dmg"
ditto -c -k --keepParent "$APP" "$ZIP"

STAGE="$(mktemp -d)"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -ov -format UDZO "$DMG"
rm -rf "$STAGE"

echo "Built: $ZIP"
echo "Built: $DMG"
