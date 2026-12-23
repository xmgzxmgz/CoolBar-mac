#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
GO="${GO:-go}"
mkdir -p dist

echo "==> macOS native app (Swift + AppleSMC)"
./build.sh

echo "==> macOS Go tray/CLI"
"$GO" build -o dist/coolbar-darwin ./cmd/coolbar

echo "==> Windows tray/CLI (WinRT BLE)"
CGO_ENABLED=0 GOOS=windows GOARCH=amd64 "$GO" build -o dist/coolbar-windows.exe ./cmd/coolbar

echo "==> Linux daemon/CLI (BlueZ BLE)"
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 "$GO" build -o dist/coolbar-linux ./cmd/coolbar

echo "==> Done:"
ls -lh dist/ CoolBar.app/Contents/MacOS/CoolBar
