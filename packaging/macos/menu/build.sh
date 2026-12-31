#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../.."
app="dist/LanHop Menu.app/Contents"
mkdir -p "$app/MacOS" "$app/Helpers"
cp packaging/macos/menu/Info.plist "$app/"
CGO_ENABLED=0 go build -o "$app/Helpers/lanhop" ./cmd/lanhop
xcrun swiftc -parse-as-library -O -target "$(uname -m)-apple-macos13.0" \
    packaging/macos/menu/Menu.swift -o "$app/MacOS/LanHopMenu"
codesign --force --sign - "$app/Helpers/lanhop"
codesign --force --sign - "$app/.."
