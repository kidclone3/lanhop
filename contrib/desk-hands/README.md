# Desk Hands

This experimental macOS app uses the MacBook camera to track two hands locally. Your left hand selects a display and your right hand moves the pointer, selects fields and controls dictation. Start in **Practice mode**. Press **Esc** to pause or **Control–Option–1** to return to the Mac.

## Before you build

Use macOS 14 or later, Apple Command Line Tools and Python 3. Remote control expects the **LanHop Desk** Mac app running as the sharer, with Control–Option–2 assigned to the Ubuntu peer. The optional Handy integration expects `/Applications/Handy.app`.

Compare `~/Library/Application Support/lanhop/layout` with [example.layout](example.layout). Keep your own machine names. The prototype expects the five display IDs shown there, two external Mac displays ordered left to right and the exact remote coordinates and sizes in the example. DP-1 must be the first remote entry. The example is also the test fixture.

## Build on the Mac

Run these commands from this directory. The test uses simulated input and a temporary signature.

```sh
./build.sh --test
security find-identity -v -p codesigning
```

Choose a valid code signing identity in your Keychain. Save its 40-character fingerprint in the ignored file `signing-certificate.sha1` or export it as `DESK_HANDS_IDENTITY`. Then run

```sh
./build.sh
open "build/Desk Hands.app"
```

Allow Camera and Accessibility on first use. Keep the signing identity, bundle identifier and app location stable across rebuilds. This build uses `local.lanhop.DeskHands`. A build with another identifier has its own permissions.

## Optional Ubuntu field search

Use an SSH alias for the logged-in desktop user. Verify the host key and set up key authentication first. Replace `ubuntu-desk` throughout with your alias. The helper uses GNOME, AT-SPI and GTK 3 through X11 or XWayland. On Ubuntu, run

```sh
sudo apt install python3-gi gir1.2-atspi-2.0 gir1.2-gtk-3.0
gsettings set org.gnome.desktop.interface toolkit-accessibility true
```

On the Mac, run

```sh
ssh -oBatchMode=yes -oStrictHostKeyChecking=yes ubuntu-desk 'mkdir -p ~/.local/lib/desk-hands'
scp remote_fields.py test_remote.py ubuntu-desk:.local/lib/desk-hands/
defaults write local.lanhop.DeskHands SSHHost -string ubuntu-desk
```

Restart Desk Hands. To test, run `python3 ~/.local/lib/desk-hands/test_remote.py` on Ubuntu with both screens attached. This opens temporary windows and moves focus between test fields. Each display should report two eligible fields and focus the second one.

## Using Desk Hands

### Find a text field

Hold a right-hand ✌️ for 0.4 seconds with your index and middle fingers spread and the other fingers curled. Desk Hands searches the selected display, or the local screen containing your pointer if none is selected. For DP-1 or HDMI-1, first select that display with your left hand. Use live mode. Practice mode only previews the pose.

Visible fields get numbered outlines. Move your open right hand (or your trackpad on a Mac display) toward a field until it turns orange. Pinch your thumb and index finger to jump there and click once. Check for the caret, then use 🤙 separately for Handy. Esc dismisses the highlights. They also close after 15 seconds.

The search uses accessibility roles and bounds without taking screenshots or requesting field values. It skips fields marked as passwords or disabled. Custom editors, covered windows and large web pages can be missed.

### Ubuntu displays

LanHop handles pointer movement. Desk Hands starts a short-lived helper through the configured SSH alias for each remote scan. The helper at ~/.local/lib/desk-hands/remote_fields.py on Ubuntu draws the outlines, returns coordinates and requests focus through AT-SPI. It has no listening port or login service. Some applications need a restart to expose fields. Wayland window positions are matched by geometry, so overlapping or identically sized windows can be ambiguous. Keep your target visible and check the caret.

If Ubuntu confirms focus, 🤙 reuses that field. If focus is unconfirmed, verify the pointer and click manually with a thumb–index pinch. The remote helper closes after selection or timeout. It cannot monitor subsequent focus changes.

### Handy dictation

Start with Handy idle and open. Keep auto-submit off and use its standard paste setting. This feature uses Handy’s existing microphone and transcription settings. The test field inside Desk Hands accepts Enter locally.

1. **Smart mode is automatic.** If the caret is in a recognized Mac text box, leave the pointer anywhere. Dictation uses the existing caret or selection. Otherwise aim inside a text box and the gesture clicks there. If another field is already focused, click the intended one first.
2. Show an open right hand. Extend your thumb and pinky while folding your index, middle and ring fingers (🤙). Hold for 0.4 seconds until the indicator reaches 100%. Wait for Handy’s microphone indicator before speaking.
3. Swipe an open right hand to the right by about a quarter of the camera width in under 0.8 seconds. Wait for the review status and check your text.
4. Lower your hand briefly. Raise it and swipe right again to press Enter once. This sends in apps where Enter sends, and inserts a line break where Enter adds a line. Select the display again to resume the hand pointer.

Press Esc to pause and cancel. Using the mouse or typing disarms swipe submission. Practice mode shows the 🤙 pose without activating Handy. Handy controls its own history and recording storage.

On the Mac the app checks for an accessible text field, a paste from Handy, and a changed character count. Some custom editors or equal-length replacements may need manual submission. For remote screens, select the display first. If you did not use field search, check **Remote field already focused** before switching to the remote display to skip the click, or leave it unchecked to click at the pointer. This option resets on app launch. On LanHop it can see the Handy paste request but cannot verify remote focus or delivery. Confirm the remote text visually before the second swipe. If a paste cannot be detected, Enter stays disabled.

### Camera preview

The mirrored view shows the same frame used to recognize gestures. Both hands use the same finger colors. The thumb is red, index yellow, middle green, ring blue and pinky pink. White circles mark a detected touch or the two extended tips of the right-hand 🤙 pose. The orange L badge marks the display hand and the cyan R badge marks the pointer hand. The white-ringed dot shows the exact point used for movement. The L and R badges follow the hand identified by Apple Vision, anywhere in the frame. A yellow question mark means the hand label is uncertain, duplicated or still stabilizing. White means too few reliable landmarks. Unassigned hands cannot control the pointer or select screens.

Move the left dot within the centered dashed rectangle to aim across the monitor map. The labels above the hands show the detected pose or current action. Check **Practice mode** to try gestures without sending pointer input or switching computers. Uncheck it and reselect a display to resume. **Pause** clears the image and stops the camera. No camera images are stored.

### Controls

1. Raise your **open left palm** anywhere in the camera view. Move the orange dot onto a display. Hold steady for about 0.7 seconds, until the tile fills and the display name appears. Lower the left hand before selecting again.
2. Raise your **right hand** with thumb and index apart. Move your hand to steer. The pointer starts at the selected screen's center. Lower your hand for a moment to reposition it.
3. Pinch thumb and index together, then release to click. Hold for a third of a second and move to drag. Pinch thumb and ring finger with index and middle extended and move vertically to scroll.

Use **Escape** to pause and **Resume** to restart. Use **Control–Option–1** to return LanHop to your Mac if needed. Physical mouse movement, a click, or typing cancels gesture control. Reselect with your left palm to continue. Close the window to quit.

### Prototype limits

Check your left hand alone in Practice mode. If it consistently shows R, enable **Reverse hand labels**. Apple Vision may lose track when one hand hides the other. Separate your hands to let the labels stabilize again. No video is saved. The app observes input to pause gesture control. It does not record keys. Camera permission enables the preview. Accessibility permission enables control.

Remote positioning depends on the current LanHop Desk hotkeys, monitor order, coordinates and default speed. The app checks whether LanHop captures input, but has no remote cursor feedback. Reselect the tile if the pointer drifts. Use Control–Option–1 if remote input remains active. The app reads the existing layout and does not edit it. Quit before rearranging the monitors.
