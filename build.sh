#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

APP="CoolBar.app"
mkdir -p "$APP/Contents/MacOS"

swiftc -swift-version 5 -O \
  -framework AppKit -framework CoreBluetooth -framework UserNotifications \
  Sources/*.swift Sources/Drivers/*.swift \
  -o "$APP/Contents/MacOS/CoolBar"

cp Info.plist "$APP/Contents/Info.plist"
codesign --force --deep --sign - "$APP" 2>/dev/null || true
echo "Built $(pwd)/$APP"
