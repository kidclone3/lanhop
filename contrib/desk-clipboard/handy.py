"""Pipe a transient text selection to the running GTK peer over a private socket."""
import base64
import os
import socket
import sys
import threading

SOCKET = f"/run/user/{os.getuid()}/lanhop-handy.sock"


def request():
    line = sys.stdin.buffer.readline(1500000)
    if not line.endswith(b"\n"):
        return
    with socket.socket(socket.AF_UNIX) as client:
        client.settimeout(3)
        client.connect(SOCKET)
        client.sendall(line)
        if client.makefile("rb").readline(32) == b"READY\n":
            print("READY", flush=True)


def listen(queue):
    listener = socket.socket(socket.AF_UNIX)
    try:
        os.unlink(SOCKET)
    except FileNotFoundError:
        pass
    listener.bind(SOCKET)
    os.chmod(SOCKET, 0o600)
    listener.listen(2)

    def serve():
        while True:
            client, _ = listener.accept()
            with client:
                try:
                    client.settimeout(2)
                    line = client.makefile("rb").readline(1500000)
                    data = base64.b64decode(line.rstrip(b"\n"), validate=True)
                    if not 0 < len(data) <= 1048576 or b"\0" in data:
                        continue
                    ready = threading.Event()
                    queue(data.decode(), ready)
                    if ready.wait(1):
                        client.sendall(b"READY\n")
                except (OSError, ValueError):
                    pass

    threading.Thread(target=serve, daemon=True).start()


if __name__ == "__main__":
    request()
