#!/usr/bin/python3 -I
# SPDX-License-Identifier: MIT
"""Minimal stand-in for tailscaled's local API, for tests.

    fake-tailscaled.py SOCKET [--needs-login]

GET /localapi/v0/status, GET/PATCH /localapi/v0/prefs. After WantRunning is
set it reports "Starting" for one second, then "Running".
"""
import json
import os
import socketserver
import sys
import time
from http.server import BaseHTTPRequestHandler

STATE = {"want": "--running" in sys.argv, "since": 0.0,
         "needs_login": "--needs-login" in sys.argv, "auth_url": ""}


PEERS = {
    "nodekey:1": {"HostName": "home-server", "DNSName": "home-server.tail1234.ts.net.",
                  "TailscaleIPs": ["100.64.0.2", "fd7a:115c:a1e0::2"],
                  "ExitNodeOption": True, "Online": True},
    "nodekey:2": {"HostName": "vps", "DNSName": "vps.tail1234.ts.net.",
                  "TailscaleIPs": ["100.64.0.3"], "ExitNodeOption": True,
                  "Online": False},
    "nodekey:3": {"HostName": "Pixel 9", "DNSName": "pixel-9.tail1234.ts.net.",
                  "TailscaleIPs": ["100.64.0.4"], "Online": True},
}
PREFS = {"ControlURL": "https://controlplane.tailscale.com", "CorpDNS": True,
         "RouteAll": False, "ExitNodeIP": "", "ExitNodeAllowLANAccess": False,
         "RunSSH": False, "ShieldsUp": False, "Hostname": "",
         "AdvertiseRoutes": None}


def backend_state():
    if STATE["needs_login"]:
        return "NeedsLogin"
    if not STATE["want"]:
        return "Stopped"
    return "Running" if time.time() - STATE["since"] > 1 else "Starting"


class Handler(BaseHTTPRequestHandler):
    def address_string(self):
        return "unix"

    def _send(self, obj, code=200):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.headers.get("Host") != "local-tailscaled.sock":
            return self._send({"error": "bad host"}, 403)
        if self.path == "/localapi/v0/status":
            st = backend_state()
            ips = ["100.101.102.103", "fd7a:115c:a1e0::1"] \
                if st == "Running" else []
            return self._send({
                "BackendState": st,
                "AuthURL": STATE["auth_url"] if st == "NeedsLogin" else "",
                "CurrentTailnet": {"Name": "user@example.com"},
                "Self": {"HostName": "steamdeck",
                         "DNSName": "steamdeck.tail1234.ts.net.",
                         "TailscaleIPs": ips},
                "Peer": PEERS})
        if self.path == "/localapi/v0/prefs":
            return self._send(dict(PREFS, WantRunning=STATE["want"]))
        self._send({"error": "not found"}, 404)

    def do_POST(self):
        if self.path == "/localapi/v0/login-interactive":
            STATE["auth_url"] = "https://login.tailscale.com/a/1a2b3c4d5e"
            print("POST login-interactive", flush=True)
            self.send_response(204)
            self.end_headers()
            return
        if self.path == "/test/login-done":  # test hook: user finished sign-in
            STATE["needs_login"] = False
            STATE["since"] = time.time()
            return self._send({})
        self._send({"error": "not found"}, 404)

    def do_PATCH(self):
        if self.path != "/localapi/v0/prefs":
            return self._send({"error": "not found"}, 404)
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if body.get("WantRunningSet"):
            if body["WantRunning"] and not STATE["want"]:
                STATE["since"] = time.time()
            STATE["want"] = bool(body["WantRunning"])
        for k, v in body.items():
            if k.endswith("Set") or k == "WantRunning":
                continue
            PREFS[k] = v
        print("PATCH prefs", body, flush=True)
        self._send({"WantRunning": STATE["want"]})


class Server(socketserver.ThreadingMixIn, socketserver.UnixStreamServer):
    daemon_threads = True


if __name__ == "__main__":
    path = sys.argv[1]
    if os.path.exists(path):
        os.unlink(path)
    Server(path, Handler).serve_forever()
