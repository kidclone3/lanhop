"""Interactive integration check. Run on the Ubuntu desktop with both displays attached."""

import json
import os
import subprocess
import sys
from pathlib import Path

from remote_fields import GLib, Gtk, screens


def fixture():
    windows = []
    for x, y, _, _ in screens.values():
        win = Gtk.Window()
        win.set_title("Desk Hands · Temporary field test")
        win.set_decorated(False)
        win.set_default_size(360, 200)
        win.set_keep_above(True)
        col = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=5)
        win.add(col)
        for i, name in enumerate(
            ["Field 1", "Field 2", "Password (excluded)", "Disabled (excluded)"]
        ):
            e = Gtk.Entry()
            e.set_placeholder_text(name)
            e.set_visibility(i != 2)
            e.set_sensitive(i != 3)
            col.pack_start(e, True, True, 0)
        win.show_all()
        win.move(x + 125, y + 150)
        windows.append(win)

    def ready():
        print(os.getpid(), flush=True)
        return False

    GLib.timeout_add(500, ready)
    GLib.timeout_add_seconds(18, lambda: Gtk.main_quit() or False)
    GLib.io_add_watch(
        0, GLib.IO_HUP | GLib.IO_IN, lambda *args: Gtk.main_quit() or False
    )
    Gtk.main()


def check():
    helper = Path(__file__).with_name("remote_fields.py")
    with subprocess.Popen(
        [sys.executable, __file__, "--fixture"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        text=True,
    ) as app:
        pid = int(app.stdout.readline())
        for monitor in ("HDMI-1", "DP-1"):
            with subprocess.Popen(
                [sys.executable, str(helper), monitor, str(pid)],
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                text=True,
            ) as peer:
                boxes = json.loads(peer.stdout.readline())["fields"]
                assert len(boxes) == 2, boxes
                x, y, w, h = screens[monitor]
                assert all(
                    x <= a < a + c <= x + w and y <= b < b + d <= y + h
                    for a, b, c, d in boxes
                )
                assert boxes[0][1] < boxes[1][1] < y + 250
                peer.stdin.write("s1\nf1\n")
                peer.stdin.flush()
                assert json.loads(peer.stdout.readline()) == {"focused": True}
                assert peer.wait(timeout=3) == 0
                print(monitor, "two eligible fields, second focused")


if __name__ == "__main__":
    if sys.argv[1:] == ["--fixture"]:
        fixture()
    else:
        check()
