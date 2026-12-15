#!/usr/bin/env python3
"""Comprobaciones del proxy Shield (auditoría Codex sobre bc04e00).

Uso: shield_proxy_coverage_check.py <caso>
Sale 0 si el caso pasa. Casos: nonjson_unit, nonjson_e2e, tools_metadata.
"""
import http.server
import importlib.util
import json
import os
import sys
import threading
import urllib.error
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EMAIL = "private.person@example.org"
ALIAS = "alias.masked@example.net"


def load_proxy():
    spec = importlib.util.spec_from_file_location(
        "shield_proxy", os.path.join(ROOT, "scripts", "savia-shield-proxy.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    mod.mask_map = {EMAIL: ALIAS}
    mod.reverse_map = {ALIAS: EMAIL}
    return mod


def nonjson_unit(p):
    body = ("{not-json email=%s}" % EMAIL).encode()
    try:
        out, _ = p.process_request_body(body)
    except ValueError:
        return True
    print("el cuerpo no JSON se devolvio para reenvio:", out)
    return False


def nonjson_e2e(p):
    seen = []

    class Up(http.server.BaseHTTPRequestHandler):
        def do_POST(self):
            seen.append(self.rfile.read(int(self.headers.get("Content-Length", 0))))
            self.send_response(200)
            self.send_header("Content-Length", "2")
            self.end_headers()
            self.wfile.write(b"{}")

        def log_message(self, *a):
            pass

    up = http.server.HTTPServer(("127.0.0.1", 0), Up)
    threading.Thread(target=up.serve_forever, daemon=True).start()
    p.TARGET_URL = "http://127.0.0.1:%d" % up.server_port
    px = http.server.HTTPServer(("127.0.0.1", 0), p.ShieldProxyHandler)
    threading.Thread(target=px.serve_forever, daemon=True).start()
    req = urllib.request.Request(
        "http://127.0.0.1:%d/v1/messages" % px.server_port,
        data=("{not-json email=%s}" % EMAIL).encode(), method="POST")
    try:
        urllib.request.urlopen(req, timeout=10)
        status = 200
    except urllib.error.HTTPError as e:
        status = e.code
    ok = status >= 400 and not seen
    if not ok:
        print("status=%s, el upstream recibio: %r" % (status, seen))
    return ok


def tools_metadata(p):
    body = {
        "messages": [{"role": "user", "content": "hola %s" % EMAIL}],
        "tools": [{"name": "t", "description": "contacto %s" % EMAIL,
                   "input_schema": {"type": "object", "properties": {
                       "x": {"type": "string", "description": EMAIL}}}}],
        "metadata": {"user_id": EMAIL},
    }
    out, _ = p.process_request_body(json.dumps(body).encode())
    if EMAIL.encode() in out:
        print("fuga en el cuerpo enviado:", out.decode())
        return False
    return True


if __name__ == "__main__":
    case = sys.argv[1]
    sys.exit(0 if globals()[case](load_proxy()) else 1)
