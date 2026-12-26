#!/bin/bash
# Install only for the current macOS and Linux users.
set -euo pipefail
cd "$(dirname "$0")"
host=${1:-}
if [[ ! "$host" =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.@-]*$ ]]; then
  echo "Usage: bash install.sh SSH_HOST" >&2
  exit 2
fi
umask 077
dest="$HOME/Library/Application Support/DeskClipboard/standalone"
label=local.deskclipboard.sync
plist="$HOME/Library/LaunchAgents/$label.plist"
domain="gui/$(id -u)"
mkdir -p "$dest" "$HOME/Library/LaunchAgents"
tmp=$(mktemp -d "$dest/build.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
clang -isysroot "${SDKROOT:-$(xcrun --show-sdk-path)}" -mmacosx-version-min=15.0 \
  -fobjc-arc -framework AppKit sync.m -o "$tmp/DeskClipboard"
ssh -T -oBatchMode=yes -oStrictHostKeyChecking=yes "$host" \
  'set -e; umask 077; mkdir -p ~/.local/lib/desk-clipboard; cd ~/.local/lib/desk-clipboard; t=$(mktemp .peer.XXXXXX); cat > "$t"; mv "$t" peer.py' < peer.py
"$tmp/DeskClipboard" "$host" --test
python3 - "$tmp/agent.plist" "$label" "$dest/DeskClipboard" "$host" <<'PY'
import plistlib, sys
_, path, label, binary, host = sys.argv
with open(path, 'wb') as out:
    plistlib.dump(dict(Label=label, ProgramArguments=[binary, host],
                      KeepAlive=True, ThrottleInterval=10,
                      LimitLoadToSessionType="Aqua"), out)
PY
plutil -lint "$tmp/agent.plist"
launchctl bootout "$domain/$label" 2>/dev/null || true
mv "$tmp/DeskClipboard" "$dest/DeskClipboard"
mv "$tmp/agent.plist" "$plist"
launchctl bootstrap "$domain" "$plist"
