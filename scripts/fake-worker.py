#!/usr/bin/env python3
"""A harmless stand-in for the Worker the app talks to, plus one page with a known title. Nothing here touches Stripe or any real server.
Usage: fake-worker.py <port>"""
import json, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
PORT = int(sys.argv[1])
PAGE = b"<!doctype html><html><head><meta charset=utf-8><title>KTD Proof Page</title></head><body style='font:48px sans-serif;background:#fde68a'><h1>KTD Proof Page</h1><p>If you can read this on top of the app, the browser came to the front.</p></body></html>"
PRICES = {"usd": {"monthly": 5.99, "annual": 39.99, "lifetime": 81.99, "annualNow": 29.99, "annualFirstYear": 29.99}}
class H(BaseHTTPRequestHandler):
    def _send(self, body, ctype="application/json", code=200):
        self.send_response(code); self.send_header("content-type", ctype); self.send_header("content-length", str(len(body))); self.end_headers(); self.wfile.write(body)
    def do_GET(self):
        p = self.path.split("?")[0]
        if p == "/page": return self._send(PAGE, "text/html; charset=utf-8")
        if p == "/api/prices": return self._send(json.dumps(PRICES).encode())
        if p == "/api/link/poll": return self._send(json.dumps({"claimed": False, "expired": False}).encode())
        self._send(b"{}")
    def do_POST(self):
        n = int(self.headers.get("content-length") or 0); self.rfile.read(n)
        p = self.path.split("?")[0]
        if p == "/api/link/start": return self._send(json.dumps({"code": "TEST-0001", "expiresInSeconds": 900}).encode())
        if p == "/api/checkout": return self._send(json.dumps({"url": f"http://127.0.0.1:{PORT}/page", "session_id": "cs_test_standin"}).encode())
        self._send(b"{}")
    def log_message(self, *a): pass
HTTPServer(("127.0.0.1", PORT), H).serve_forever()
