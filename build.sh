#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

APP="CoolBar.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -swift-version 5 -O \
  -framework AppKit -framework CoreBluetooth -framework UserNotifications -framework IOKit \
  Sources/*.swift Sources/Drivers/*.swift Sources/MacSMC/*.swift \
  -o "$APP/Contents/MacOS/CoolBar"

swiftc -swift-version 5 -O -framework IOKit \
  Sources/MacSMC/*.swift Sources/CoolBarHelper/main.swift \
  -o "$APP/Contents/Resources/coolbar-helper"

cp scripts/install-helper.sh "$APP/Contents/Resources/"
cp Assets/AppIcon.icns "$APP/Contents/Resources/"
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP" 2>/dev/null || true
echo "Built $(pwd)/$APP"
