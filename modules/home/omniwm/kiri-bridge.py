#!/usr/bin/env python3
"""Loopback action bridge for the OmniShell `kiri` widget.

A widget cannot run a process and cannot POST to a unix socket, so the Stop
button in each container row cannot talk to Kiri's daemon directly. This
process is the one thing a widget can reach: an HTTP endpoint on 127.0.0.1 that
does the call itself.

    POST /stop  container=<name>   -> {"ok": true}

It speaks the Docker Engine API over Kiri's own socket
(`~/.kiri/run/docker.sock`), which is the same endpoint `docker stop` uses, so
the result is indistinguishable from stopping the container by hand. The
daemon is asleep only when nothing is running, so stopping an already-stopped
container is a no-op rather than a VM wake.

Loopback only, the name is validated, and the request has to have come from
loopback. Any local process can already reach the socket, but so can any page the
browser has open — a cross-origin form POST to 127.0.0.1 is sent, and CORS only
stops the page reading the reply — which is what the `Host` and `Origin` checks
below refuse. The name check is what stops this becoming a path-smuggling hole
into `/containers/...`.
"""

import json
import os
import re
import socket
import sys
from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs

SOCKET = os.path.expanduser("~/.kiri/run/docker.sock")
PORT = 47833
NAME = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.-]{0,254}$")

# A `Host` or `Origin` that names this machine. The port is optional because a
# client may omit it, and `localhost` is allowed for the same reason it is
# loopback: a rebound page cannot claim it.
LOOPBACK = re.compile(r"^(127\.0\.0\.1|localhost|\[::1\])(:\d+)?$")
SCHEME = re.compile(r"^https?://")


class UnixConnection(HTTPConnection):
    """HTTP over the daemon's unix socket."""

    def __init__(self, path, timeout):
        super().__init__("localhost", timeout=timeout)
        self._path = path

    def connect(self):
        sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        sock.settimeout(self.timeout)
        sock.connect(self._path)
        self.sock = sock


def docker(method, path, timeout=20):
    conn = UnixConnection(SOCKET, timeout)
    try:
        conn.request(method, path, headers={"Host": "localhost"})
        response = conn.getresponse()
        return response.status, response.read()
    finally:
        conn.close()


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    # socketserver applies `timeout` to the connection, so a client that opens the
    # socket and then stops talking cannot hold a thread open.
    timeout = 10

    # The widget sends neither header, so requiring both to be loopback costs it
    # nothing. A missing `Host` is tolerated — a browser always sends one, so that
    # is not the rebinding case — while a `Host` naming anything but loopback is
    # refused, and so is a non-loopback `Origin` (a cross-site form post).
    def from_loopback(self):
        host = (self.headers.get("Host") or "").strip()
        if host and not LOOPBACK.match(host):
            return False
        origin = (self.headers.get("Origin") or "").strip()
        return not origin or bool(LOOPBACK.match(SCHEME.sub("", origin)))

    def log_message(self, fmt, *args):
        # Launchd already keeps stderr; one line per action is enough.
        sys.stderr.write("kiri-bridge: " + (fmt % args) + "\n")

    def reply(self, status, payload):
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        if not self.from_loopback():
            # The body is left unread, so the connection cannot be reused.
            self.close_connection = True
            return self.reply(403, {"error": "not a loopback request"})
        length = int(self.headers.get("Content-Length") or 0)
        form = parse_qs(self.rfile.read(length).decode("utf-8", "replace")) if length else {}
        if self.path != "/stop":
            return self.reply(404, {"error": "unknown path"})
        name = (form.get("container") or [""])[0].strip().lstrip("/")
        if not NAME.match(name):
            return self.reply(400, {"error": "bad container name"})
        try:
            status, body = docker("POST", "/containers/%s/stop?t=10" % name)
        except OSError as error:
            return self.reply(502, {"error": "kiri daemon unreachable: %s" % error})
        if status in (204, 304):
            return self.reply(200, {"ok": True, "container": name})
        return self.reply(502, {"error": body.decode("utf-8", "replace")[:200], "status": status})


def main():
    if not os.path.exists(SOCKET):
        sys.stderr.write("kiri-bridge: no %s; waiting for the daemon\n" % SOCKET)
        while not os.path.exists(SOCKET):
            import time

            time.sleep(5)
    try:
        server = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    except OSError as error:
        # The port is compiled into the widget's URL, so a port that is already taken
        # is a startup failure rather than something to work around: launchd
        # restarts this after its ThrottleInterval, and the bar item stays hidden.
        sys.stderr.write("kiri-bridge: cannot bind 127.0.0.1:%d: %s\n" % (PORT, error))
        return 1
    sys.stderr.write("kiri-bridge: listening on 127.0.0.1:%d\n" % PORT)
    server.serve_forever()
    return 0


if __name__ == "__main__":
    sys.exit(main())
