import base64
import os
import subprocess
import sys

for line in subprocess.check_output(
    ["systemctl", "--user", "show-environment"], text=True
).splitlines():
    k, _, v = line.partition("=")
    if k in ("DISPLAY", "XAUTHORITY"):
        os.environ[k] = v
os.environ["GDK_BACKEND"] = "x11"
import gi

gi.require_version("Gtk", "3.0")
from gi.repository import Gdk, GLib, Gtk

if not Gtk.init_check()[0]:
    sys.exit(1)
test = "--test" in sys.argv
cb = Gtk.Clipboard.get(
    Gdk.Atom.intern("DESK_SYNC_TEST", False) if test else Gdk.SELECTION_CLIPBOARD
)
last = None
pending = 0


def publish():
    global pending, last
    pending = 0
    ok, targets = cb.wait_for_targets()
    if not ok or any(
        t.name()
        in (
            "x-kde-passwordManagerHint",
            "text/uri-list",
            "x-special/gnome-copied-files",
        )
        for t in targets
    ):
        last = None
        return False
    text = cb.wait_for_text()
    if text and text != last and len(text.encode()) <= 1048576:
        print(base64.b64encode(text.encode()).decode(), flush=True)
    last = text
    return False


def changed(*args):
    global pending
    if pending:
        GLib.source_remove(pending)
    pending = GLib.timeout_add(180, publish)


def receive(fd, condition):
    global last
    line = sys.stdin.buffer.readline(1500000)
    if not line:
        Gtk.main_quit()
        return False
    data = base64.b64decode(line.strip(), validate=True)
    if data and len(data) <= 1048576 and b"\0" not in data:
        last = data.decode()
        cb.set_text(last, -1)
        Gdk.Display.get_default().sync()
        if test and cb.wait_for_text() == "Mac test ü":
            GLib.timeout_add(500, lambda: cb.set_text("Ubuntu test 中文", -1))
    return True


cb.connect("owner-change", changed)
GLib.io_add_watch(0, GLib.IO_IN | GLib.IO_HUP, receive)
print("READY", flush=True)
Gtk.main()
