# Desk Clipboard for macOS and Ubuntu

This optional helper synchronizes plain text over SSH when a Linux system
service can handle keyboard and mouse input but cannot access the logged-in
desktop's clipboard. The Mac runs an AppKit client. SSH starts a GTK 3 peer
as the Ubuntu desktop user. No changes to LanHop's Go code or receiver service
are needed.

**Privacy** — While connected, new copies of text up to 1 MiB travel in
both directions, even without switching screens. This can include passwords
or tokens. The helper skips some private clipboard formats, but applications
can put sensitive data on the clipboard as ordinary text. Use only with a
trusted desktop. It does not transfer files or images. Avoid running two
clipboard synchronizers for the same pair of computers.

## Install

Use macOS 15 or newer with Command Line Tools and Python 3. Ubuntu needs a
running X11 or Xwayland session, a systemd user manager with DISPLAY and
XAUTHORITY, Python 3, python3-gi and gir1.2-gtk-3.0. On Wayland, desktop
integration depends on the compositor's clipboard bridge.

From this directory on the Mac, replace `ubuntu-desk` with a verified SSH
host alias for the logged-in Ubuntu desktop user. Check that key-based SSH
works without prompting. Installation replaces the peer script at
`~/.local/lib/desk-clipboard/peer.py` on that host.

```sh
ssh -oBatchMode=yes -oStrictHostKeyChecking=yes ubuntu-desk true
bash install.sh ubuntu-desk
```

If the default SDK is incompatible with your linker, set SDKROOT to a
compatible installed SDK before running the installer.

The installer builds locally, runs a two-way Unicode test with separate
clipboards, then registers a login agent. The test leaves the normal
clipboards alone. To test again, run the following on the Mac.

```sh
"$HOME/Library/Application Support/DeskClipboard/standalone/DeskClipboard" ubuntu-desk --test
```

## Use and pause

Copy on one desktop, wait a moment, and paste on the other. Use Command+V
on macOS and Ctrl+V in most Ubuntu applications. The helper only follows
new changes after connecting. Simultaneous copies can overwrite one another.

The agent retries after disconnects and follows the Mac's LanHop v0.1.2
clipboard switch. Without the off marker, sharing is enabled. The helper
runs independently of LanHop's keyboard connection.

```sh
LH=/Applications/lanhop.app/Contents/MacOS/lanhop
"$LH" clipboard off
# Resume text only
"$LH" files off
"$LH" clipboard on
```

## Remove

Run on the Mac, using the same host alias. This leaves LanHop installed.

```sh
launchctl bootout "gui/$(id -u)/local.deskclipboard.sync"
rm -f "$HOME/Library/LaunchAgents/local.deskclipboard.sync.plist"
rm -f "$HOME/Library/Application Support/DeskClipboard/standalone/DeskClipboard"
ssh ubuntu-desk 'rm -f ~/.local/lib/desk-clipboard/peer.py'
```
