"""Short-lived Ubuntu field picker for Desk Hands. Its wire format contains geometry only."""

import collections
import json
import os
import signal
import subprocess
import sys
import time

os.environ["XDG_RUNTIME_DIR"] = "/run/user/" + str(os.getuid())
os.environ["DBUS_SESSION_BUS_ADDRESS"] = (
    "unix:path=" + os.environ["XDG_RUNTIME_DIR"] + "/bus"
)
for line in subprocess.check_output(
    ["systemctl", "--user", "show-environment"], text=True
).splitlines():
    key, _, v = line.partition("=")
    if key in ("DISPLAY", "XAUTHORITY"):
        os.environ[key] = v
os.environ["GDK_BACKEND"] = "x11"
import gi

gi.require_version("Atspi", "2.0")
gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
from gi.repository import Atspi as A
from gi.repository import Gdk, GLib, Gtk

A.set_timeout(160, 400)
S = A.StateType
screens = {"DP-1": (1080, 0, 1920, 1080), "HDMI-1": (0, 585, 1080, 1920)}


def rect(n, kind=A.CoordType.SCREEN):
    b = n.get_extents(kind)
    return b.x, b.y, b.width, b.height


def inside(r, x, y):
    return r[0] <= x < r[0] + r[2] and r[1] <= y < r[1] + r[3]


def kids(n, limit=600):
    return [
        v
        for i in range(min(limit, n.get_child_count()))
        if (v := n.get_child_at_index(i))
    ]


def actors(apps):
    # Mutter exposes the window stack as anonymous surfaces, back to front.
    result = []
    shell = next((a for a in apps if a.get_name() == "gnome-shell"), None)
    if shell:
        for top in kids(shell):
            for group in kids(top):
                for layer in kids(group):
                    for n in kids(layer):
                        if n.get_state_set().contains(S.SHOWING) and n.get_name() in (
                            "Wayland window",
                            "X11 window",
                        ):
                            result.append(rect(n))
    return result


def location(frame, stack):
    f = rect(frame)
    matches = [j for j, b in enumerate(stack) if b[2:] == f[2:]]
    if f[:2] != (0, 0):
        return f, max([j for j in matches if stack[j] == f], default=-1)
    if not matches:
        return None, None
    if len(matches) > 1 and not frame.get_state_set().contains(S.ACTIVE):
        return None, None
    return stack[matches[-1]], matches[-1]


def fields(frame, limit):
    q = collections.deque([frame])
    count = 0
    while q and time.monotonic() < limit and count < 4500:
        n = q.popleft()
        count += 1
        try:
            role = n.get_role()
            if role in (
                A.Role.PASSWORD_TEXT,
                A.Role.TERMINAL,
                A.Role.LABEL,
                A.Role.IMAGE,
                A.Role.PUSH_BUTTON,
                A.Role.MENU_BAR,
                A.Role.STATIC,
            ):
                continue
            state = n.get_state_set()
            if state.contains(S.EDITABLE):
                if (
                    state.contains(S.SHOWING)
                    and state.contains(S.VISIBLE)
                    and state.contains(S.ENABLED)
                    and not state.contains(S.READ_ONLY)
                ):
                    yield n
                continue
            q.extend(kids(n))
        except GLib.Error:
            pass


def geometry(n, frame, stack, screen):
    origin, layer = location(frame, stack)
    if not origin:
        return None
    x, y, w, h = rect(n, A.CoordType.WINDOW)
    x += origin[0]
    y += origin[1]
    cx, cy = x + w // 2, y + h // 2
    if w < 18 or h < 10 or not inside(screen, cx, cy) or not inside(origin, cx, cy):
        return None
    if layer >= 0 and any(inside(other, cx, cy) for other in stack[layer + 1 :]):
        return None
    x1 = max(screen[0], x)
    y1 = max(screen[1], y)
    x2 = min(screen[0] + screen[2], x + w)
    y2 = min(screen[1] + screen[3], y + h)
    return (x1, y1, x2 - x1, y2 - y1)


def scan(screen, only=0):
    apps = kids(A.get_desktop(0))
    stack = actors(apps)
    frames = []
    for app in apps:
        try:
            if only and app.get_process_id() != only:
                continue
            if app.get_name() in ("gnome-shell", "gjs", "remote_fields.py"):
                continue
            for f in kids(app):
                st = f.get_state_set()
                if not st.contains(S.SHOWING) or st.contains(S.ICONIFIED):
                    continue
                org, _ = location(f, stack)
                if org and inside(screen, org[0] + org[2] // 2, org[1] + org[3] // 2):
                    frames.append((st.contains(S.ACTIVE), f))
        except GLib.Error:
            continue
    result = {}
    until = time.monotonic() + 2.4
    for _, frame in sorted(frames, key=lambda a: not a[0]):
        try:
            for n in fields(frame, until):
                r = geometry(n, frame, stack, screen)
                if r:
                    result.setdefault(r, (n, frame))
        except GLib.Error:
            pass
    return [(r, *result[r]) for r in sorted(result, key=lambda b: (b[1], b[0]))[:50]]


def respond(**kw):
    print(json.dumps(kw, separators=(",", ":")), flush=True)


def run():
    signal.alarm(30)
    name = sys.argv[1]
    screen = screens[name]
    x, y, w, h = screen
    display = Gdk.Display.get_default()
    actual = set()
    for i in range(display.get_n_monitors()):
        g = display.get_monitor(i).get_geometry()
        actual.add((g.x, g.y, g.width, g.height))
    if screen not in actual:
        respond(error="layout")
        return
    found = scan(screen, int(sys.argv[2]) if len(sys.argv) > 2 else 0)
    if not found:
        respond(fields=[])
        return
    choice = 0
    win = Gtk.Window(type=Gtk.WindowType.POPUP)
    win.set_visual(win.get_screen().get_rgba_visual())
    win.set_app_paintable(True)
    win.set_accept_focus(False)
    win.set_focus_on_map(False)
    win.set_default_size(w, h)
    win.move(x, y)
    win.set_keep_above(True)
    css = Gtk.CssProvider()
    css.load_from_data(b"""
    #desk-overlay {background-color: transparent; background-image: none;}
    .fieldbox {border: 2px solid #24ceff; border-radius: 6px; background-color: rgba(36,206,255,.08);}
    .badge {background-color:#24ceff; color:#111; font-weight:bold; border-radius:5px;}
    .fieldbox.chosen {border: 3px solid #ff9517; background-color:rgba(255,149,23,.15);}
    .badge.chosen {background-color:#ff9517;}
    """)
    Gtk.StyleContext.add_provider_for_screen(
        win.get_screen(), css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
    )
    win.set_name("desk-overlay")
    fixed = Gtk.Fixed()
    win.add(fixed)
    pairs = []
    for i, (r, _, _) in enumerate(found):
        xx, yy, ww, hh = r
        xx -= x
        yy -= y
        box = Gtk.Label()
        box.set_size_request(ww, hh)
        box.get_style_context().add_class("fieldbox")
        fixed.put(box, xx, yy)
        badge = Gtk.Label(label=str(i + 1))
        badge.set_size_request(24, 22)
        badge.get_style_context().add_class("badge")
        fixed.put(badge, max(0, xx - 26), max(0, min(h - 22, yy + hh // 2 - 11)))
        pairs.append((box, badge))

    def paint():
        for j, pair in enumerate(pairs):
            for widget in pair:
                style = widget.get_style_context()
                if j == choice:
                    style.add_class("chosen")
                else:
                    style.remove_class("chosen")

    paint()
    win.realize()
    win.get_window().set_pass_through(True)
    win.show_all()
    win.move(x, y)

    def focus(i):
        r, n, frame = found[i]
        try:
            n.clear_cache()
            frame.clear_cache()
            st = n.get_state_set()
            if (
                not all(st.contains(k) for k in (S.EDITABLE, S.SHOWING, S.ENABLED))
                or n.get_role() == A.Role.PASSWORD_TEXT
                or geometry(n, frame, actors(kids(A.get_desktop(0))), screen) != r
            ):
                respond(error="stale")
                Gtk.main_quit()
                return False
            if not st.contains(S.FOCUSED):
                n.grab_focus()

            def check():
                try:
                    n.clear_cache()
                    frame.clear_cache()
                    good = n.get_state_set().contains(
                        S.FOCUSED
                    ) and frame.get_state_set().contains(S.ACTIVE)
                    respond(focused=good)
                except GLib.Error:
                    respond(error="stale")
                Gtk.main_quit()
                return False

            GLib.timeout_add(180, check)
        except GLib.Error:
            respond(focused=False)
            Gtk.main_quit()
        return False

    buf = b""

    def read(fd, cond):
        nonlocal buf, choice
        data = os.read(fd, 512)
        if not data:
            Gtk.main_quit()
            return False
        buf += data
        if len(buf) > 1024:
            Gtk.main_quit()
            return False
        while b"\n" in buf:
            line, buf = buf.split(b"\n", 1)
            if line == b"quit":
                Gtk.main_quit()
                return False
            if len(line) < 2 or not line[1:].isdigit():
                continue
            i = int(line[1:])
            if not 0 <= i < len(found):
                continue
            if line[:1] == b"s":
                choice = i
                paint()
            if line[:1] == b"f":
                win.hide()
                GLib.timeout_add(75, focus, i)
                return False
        return True

    GLib.io_add_watch(0, GLib.IO_IN | GLib.IO_HUP, read)
    GLib.timeout_add_seconds(18, lambda: Gtk.main_quit() or False)

    def ready():
        a, b = win.get_position()
        if (a, b) != (x, y):
            respond(error="layout")
            Gtk.main_quit()
        else:
            respond(fields=[v[0] for v in found])
        return False

    GLib.timeout_add(75, ready)
    Gtk.main()


if __name__ == "__main__":
    run()
