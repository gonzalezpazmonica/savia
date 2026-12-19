#!/usr/bin/env python3
"""Daemon del Shield simulado para tests: /health siempre 200, /gate con
el estado y cuerpo que se pidan. Escribe el puerto elegido en un fichero.

Uso: shield-mock-daemon.py <fichero-puerto> <status-gate> <cuerpo-gate>
"""
import http.server
import sys

PORT_FILE, STATUS, BODY = sys.argv[1], int(sys.argv[2]), sys.argv[3].encode()


class H(http.server.BaseHTTPRequestHandler):
    def _send(self, status, body):
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/health":
            self._send(200, b'{"status":"ok"}')
        else:
            self._send(404, b'{"error":"not found"}')

    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0))
        if n:
            self.rfile.read(n)
        self._send(STATUS, BODY)

    def log_message(self, *a):
        pass


s = http.server.HTTPServer(("127.0.0.1", 0), H)
with open(PORT_FILE, "w") as f:
    f.write(str(s.server_address[1]))
s.serve_forever()
