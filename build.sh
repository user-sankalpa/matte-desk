#!/bin/zsh
# Builds, packages, signs and zips Matte Desk, then installs it to ~/Applications.
# Usage: ./build.sh [--no-install]
set -euo pipefail
cd "${0:A:h}"
APP=MatteDesk.app
INSTALLED="$HOME/Applications/$APP"

mkdir -p build
swift build -c release
# A second build for Intel Macs, joined into one app that runs on both.
swift build -c release --triple x86_64-apple-macosx13.0 --scratch-path .build/intel
BIN=build/MatteDesk-universal
lipo -create -output "$BIN" "$(swift build -c release --show-bin-path)/MatteDesk" \
  "$(swift build -c release --triple x86_64-apple-macosx13.0 --scratch-path .build/intel --show-bin-path)/MatteDesk"
if [[ ! -f build/AppIcon.icns || scripts/make_icon.swift -nt build/AppIcon.icns ]]; then
  swiftc -o build/make_icon scripts/make_icon.swift
  build/make_icon build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi

rm -rf "$APP" MatteDesk.zip
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MatteDesk"
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.local.mattedesk</string>
  <key>CFBundleName</key><string>Matte Desk</string>
  <key>CFBundleDisplayName</key><string>Matte Desk</string>
  <key>CFBundleExecutable</key><string>MatteDesk</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
plutil -lint -s "$APP/Contents/Info.plist"
xattr -cr "$APP"
codesign --force --deep -s - "$APP"
codesign --verify --strict "$APP"
ditto -c -k --keepParent "$APP" MatteDesk.zip

if [[ "${1:-}" != "--no-install" ]]; then
  # Quit the installed copy first, if it is running, so the new one can replace it.
  pkill -f "^$INSTALLED/Contents/MacOS/MatteDesk" && sleep 1 || true
  mkdir -p "$HOME/Applications"
  rm -rf "$INSTALLED"
  ditto "$APP" "$INSTALLED"
  echo "Installed $INSTALLED"
fi
echo "Built $PWD/$APP and MatteDesk.zip"
