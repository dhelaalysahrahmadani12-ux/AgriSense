# -*- coding: utf-8 -*-
"""Server Firebase palsu (Auth + Realtime Database REST) untuk uji lokal."""
import json, threading, time
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import urlparse

DB = {}


def _resolve_sv(x):
    if isinstance(x, dict):
        if x == {".sv": "timestamp"}:
            return int(time.time() * 1000)
        return {k: _resolve_sv(v) for k, v in x.items()}
    return x


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _send(self, obj, code=200):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0))
        self.rfile.read(n)
        if "signInWithPassword" in self.path:
            return self._send({"idToken": "tok", "refreshToken": "ref", "expiresIn": "3600"})
        return self._send({"id_token": "tok", "refresh_token": "ref", "expires_in": "3600"})

    def _node(self):
        parts = [p for p in urlparse(self.path).path.replace(".json", "").split("/") if p]
        return parts

    def do_GET(self):
        cur = DB
        for p in self._node():
            cur = cur.get(p) if isinstance(cur, dict) else None
        self._send(cur)

    def do_PUT(self):
        n = int(self.headers.get("Content-Length", 0))
        data = _resolve_sv(json.loads(self.rfile.read(n)))
        parts = self._node()
        cur = DB
        for p in parts[:-1]:
            cur = cur.setdefault(p, {})
        cur[parts[-1]] = data
        self._send(data)


def start(port=0):
    srv = HTTPServer(("127.0.0.1", port), H)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv
