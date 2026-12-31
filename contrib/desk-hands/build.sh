#!/bin/bash
# The same local signing identity preserves the application's designated requirement.
set -euo pipefail
cd "$(dirname "$0")"
sdk="${SDKROOT:-$(xcrun --sdk macosx --show-sdk-path)}"
mkdir -p build
tmp=$(mktemp -d build/stage.XXXXXXXX)
trap 'python3 -c "import shutil,sys; shutil.rmtree(sys.argv[1])" "$tmp"' EXIT
app="$tmp/Desk Hands.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp Info.plist "$app/Contents/"
cp example.layout "$app/Contents/Resources/"
clang -isysroot "$sdk" -mmacosx-version-min=14.0 -fobjc-arc -O2 DeskHands.m \
  -framework Cocoa -framework AVFoundation -framework CoreMedia -framework CoreImage \
  -framework Vision -framework ApplicationServices -o "$app/Contents/MacOS/DeskHands"
if [[ "${1:-}" == --test ]]; then
  codesign --force -s - "$app"
  "$app/Contents/MacOS/DeskHands" --test
  exit
fi
identity="${DESK_HANDS_IDENTITY:-}"
if [[ -z "$identity" && -f signing-certificate.sha1 ]]; then
  identity=$(cat signing-certificate.sha1)
fi
if ! [[ "$identity" =~ ^[0-9A-Fa-f]{40}$ ]]; then
  echo "Set DESK_HANDS_IDENTITY to a code-signing certificate fingerprint. See README.md." >&2
  exit 1
fi
requirement="identifier \"local.lanhop.DeskHands\" and certificate leaf = H\"$identity\""
codesign --force -s "$identity" --timestamp=none -r="designated => $requirement" "$app"
codesign --verify --strict -R="$requirement" "$app"
"$app/Contents/MacOS/DeskHands" --test
destination="build/Desk Hands.app"
if [[ -e "$destination" ]]; then
  mv "$destination" "$tmp/previous.app"
fi
if ! mv "$app" "$destination"; then
  if [[ -d "$tmp/previous.app" ]]; then mv "$tmp/previous.app" "$destination"; fi
  exit 1
fi
echo "Built $destination"
