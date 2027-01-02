"""Run as the existing lanhop service user. LanHop authenticates every connection."""
import json
import os
from pathlib import Path
import shutil
import signal
import socket
import subprocess
import tempfile
import time


def select_peer(path, name, address=None):
    raw = path.read_bytes()
    data = json.loads(raw)
    peer, = [p for p in data["peers"] if p["name"] == name]
    current = peer["address"]
    if not address or current == address:
        return current
    backup = path.with_name("peers.json.before-failover")
    if not backup.exists():
        shutil.copy2(path, backup)
    peer["address"] = address
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as f:
        json.dump(data, f, indent=2)
        f.write("\n")
    if path.read_bytes() != raw:
        os.unlink(f.name)
        raise RuntimeError("Pairing changed while switching networks")
    os.replace(f.name, path)
    print(f"Selecting {name} at {address}", flush=True)
    return address


def reachable(ip, port):
    try:
        with socket.create_connection((ip, port), timeout=1):
            return True
    except OSError:
        return False


def discover(name):
    try:
        return socket.gethostbyname_ex(name + ".local")[2]
    except OSError:
        return []


def alternative(current, primary, wifi, name, port):
    candidates = [primary, wifi]
    for ip in candidates:
        if ip != current and reachable(ip, port):
            return ip
    for ip in discover(name):
        if ip not in candidates and ip != current and reachable(ip, port):
            return ip
    return current


def stop(child):
    if child.poll() is None:
        child.terminate()
        try:
            child.wait(timeout=5)
        except subprocess.TimeoutExpired:
            child.kill()
            child.wait()


def supervise(name, primary, wifi):
    directory = Path.home() / ".config/lanhop"
    path = directory / "peers.json"
    current, number = select_peer(path, name).rsplit(":", 1)
    port = int(number)
    if current != primary and reachable(primary, port):
        current = primary
    while True:
        address = f"{current}:{port}"
        select_peer(path, name, address)
        child = subprocess.Popen(["/usr/local/bin/lanhop", "receive", "--from", name])
        missed = restored = 0
        try:
            while True:
                time.sleep(3)
                if child.poll() is not None:
                    return child.returncode
                try:
                    status = (directory / "status").read_text().splitlines()
                except FileNotFoundError:
                    status = []
                connected = "state=connected" in status and "address=" + address in status
                missed = 0 if connected else missed + 1
                if missed >= 2:
                    target = alternative(current, primary, wifi, name, port)
                    if target != current:
                        current = target
                        break
                elif connected and current != primary:
                    # Avoid opening idle TCP sessions on a healthy receiver.
                    ping = subprocess.run(["/usr/bin/ping", "-n", "-c1", "-W1", primary],
                                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                    restored = restored + 1 if ping.returncode == 0 else 0
                    if restored >= 3 and reachable(primary, port):
                        current = primary
                        break
        finally:
            stop(child)


if __name__ == "__main__":
    def shutdown(*_):
        raise SystemExit(0)

    signal.signal(signal.SIGTERM, shutdown)
    raise SystemExit(supervise(os.environ["LANHOP_PEER"], os.environ["LANHOP_DOCK"],
                               os.environ["LANHOP_WIFI"]))
