#!/usr/bin/env python3
"""Comprobación con Chromium real de la guarda de navegación (nav_url_guard).

127.0.0.1 hace de destino «público» y 127.0.0.2 de «privado» (servidores HTTPS
locales con certificado autofirmado). Imprime una línea JSON con lo medido:
peticiones recibidas por el servidor privado, URL final y cuerpo de cada caso.

Rebinding: para la guarda (Python), `rebind.test` resuelve a la IP pública;
para Chromium (--host-resolver-rules) y el cliente de `route.fetch` (preload de
Node) resuelve a la privada, como haría un DNS que cambia tras la validación.
`flip.test` además cambia en la propia guarda: pública la primera vez.
Uso: nav_guard_chromium_check.py <dir-scripts> <dir-cert>
Salida 3: Playwright o Chromium no disponibles (no es un fallo de la guarda).
"""
import json
import os
import socket
import ssl
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PUB, PRIV = "127.0.0.1", "127.0.0.2"
hits = {"priv": [], "pub": []}
state = {"port": 0}
REBIND, FLIP = "rebind.test", "flip.test"
NODE_DNS = """
const dns = require('dns');
const real = dns.lookup;
dns.lookup = function (host, options, cb) {
  if (typeof options === 'function') { cb = options; options = {}; }
  if (host !== 'rebind.test' && host !== 'flip.test') return real.call(dns, host, options, cb);
  if (options && options.all) return process.nextTick(cb, null, [{address: 'PRIV', family: 4}]);
  process.nextTick(cb, null, 'PRIV', 4);
};
const realAsync = dns.promises.lookup;
dns.promises.lookup = async function (host, options) {
  if (host !== 'rebind.test' && host !== 'flip.test') return realAsync.call(dns.promises, host, options);
  const answer = {address: 'PRIV', family: 4};
  return options && options.all ? [answer] : answer;
};
"""


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _send(self, code, body=b"", headers=()):
        self.send_response(code)
        for k, v in headers:
            self.send_header(k, v)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        who = "priv" if self.server.server_address[0] == PRIV else "pub"
        hits[who].append(self.path)
        p = state["port"]
        pub, priv = f"https://{PUB}:{p}", f"https://{PRIV}:{p}"
        routes = {
            "/home": (200, b"PUB-OK", ()),
            "/redir": (302, b"", [("Location", f"{priv}/x")]),
            "/redirpub": (302, b"", [("Location", "/home")]),
            "/chain": (302, b"", [("Location", f"{pub}/redir")]),
            "/chain3": (302, b"", [("Location", f"{pub}/redirpub2")]),
            "/redirpub2": (302, b"", [("Location", f"{pub}/chain")]),
            "/loop": (302, b"", [("Location", f"{pub}/loop")]),
            "/setck": (200, b"SET", [("Set-Cookie", "CK=sid=abc; Path=/")]),
            "/getck": (200, (self.headers.get("Cookie") or "").encode(), ()),
            "/form": (200, b'<form id=f method=post action="/post"><input name=a value=1></form>', [("Content-Type", "text/html")]),
            "/x": (200, b"PRIV-REACHED", ()),
            "/sub": (200, f'<img src="https://{REBIND}:{p}/x"><img src="{priv}/x">SUB'.encode(),
                     [("Content-Type", "text/html")]),
        }
        code, body, hdr = routes.get(self.path, (404, b"", ()))
        self._send(code, body, hdr)

    def do_POST(self):
        who = "priv" if self.server.server_address[0] == PRIV else "pub"
        hits[who].append(self.path)
        n = int(self.headers.get("Content-Length") or 0)
        self._send(200, b"POSTED=" + self.rfile.read(n))


def server_ssl_context(certdir):
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2  # no depender del valor por defecto
    ctx.load_cert_chain(os.path.join(certdir, "c.pem"), os.path.join(certdir, "k.pem"))
    return ctx


def main():
    scripts, certdir = sys.argv[1], sys.argv[2]
    sys.path.insert(0, scripts)
    try:
        from playwright.sync_api import sync_playwright
    except ImportError:
        print("playwright no disponible")
        return 3
    import nav_url_guard as g

    ctx_ssl = server_ssl_context(certdir)
    pub_srv = ThreadingHTTPServer((PUB, 0), Handler)
    state["port"] = pub_srv.server_address[1]
    priv_srv = ThreadingHTTPServer((PRIV, state["port"]), Handler)
    for s in (pub_srv, priv_srv):
        s.socket = ctx_ssl.wrap_socket(s.socket, server_side=True)
        threading.Thread(target=s.serve_forever, daemon=True).start()

    # Solo 127.0.0.1 cuenta como público en este experimento.
    real_check = g._check_ip

    def check(addr):
        if str(addr) != PUB:
            raise ValueError(f"destino no público: {addr}")

    g._check_ip = check
    real_getaddrinfo = socket.getaddrinfo
    flips = []

    def fake_getaddrinfo(host, port, *a, **k):
        if host in (REBIND, FLIP):
            ip = PUB
            if host == FLIP:
                ip = PRIV if flips else PUB
                flips.append(1)
            return [(socket.AF_INET, socket.SOCK_STREAM, 6, "", (ip, port or 0))]
        return real_getaddrinfo(host, port, *a, **k)

    socket.getaddrinfo = fake_getaddrinfo
    preload = os.path.join(certdir, "dns-preload.js")
    with open(preload, "w") as fh:
        fh.write(NODE_DNS.replace("PRIV", PRIV))
    os.environ["NODE_OPTIONS"] = f"--require {preload}"
    pin = getattr(g, "pinned_launch_options", lambda: {})()
    args = list(pin.pop("args", [])) + [f"--host-resolver-rules=MAP {REBIND} {PRIV},MAP {FLIP} {PRIV}",
                                       "--disable-features=LocalNetworkAccessChecks"]  # que mida la guarda, no a Chromium
    out = {}
    base = f"https://{PUB}:{state['port']}"
    with sync_playwright() as pw:
        try:
            exe = os.environ.get("NAV_GUARD_CHROMIUM") or None
            browser = pw.chromium.launch(executable_path=exe, args=args, **pin)
        except Exception as exc:  # Chromium no instalado
            print(f"chromium no disponible: {exc}")
            return 3

        def case(name, steps):
            ctx = browser.new_context(ignore_https_errors=True)
            g.install_route_guard(ctx)
            page = ctx.new_page()
            before = len(hits["priv"])
            res = {}
            try:
                steps(page, res)
            except Exception as exc:
                res["error"] = str(exc).splitlines()[0][:120]
            res["url"] = page.url
            res["priv_hits"] = len(hits["priv"]) - before
            out[name] = res
            ctx.close()

        def goto(path):
            def run(page, res):
                page.goto(base + path)
                res["body"] = page.inner_text("body") if page.url != "about:blank" else ""
            return run

        def cookie(page, res):
            page.goto(base + "/setck")
            page.goto(base + "/getck")
            res["body"] = page.inner_text("body")

        def form(page, res):
            page.goto(base + "/form")
            page.evaluate("document.getElementById('f').submit()")
            page.wait_for_load_state()
            res["body"] = page.inner_text("body")

        def named(host, path):
            def run(page, res):
                page.goto(f"https://{host}:{state['port']}{path}")
                res["body"] = page.inner_text("body")
            return run

        def subresources(page, res):
            page.goto(base + "/sub", wait_until="load")
            res["body"] = page.inner_text("body").strip()

        case("rebind", named(REBIND, "/home"))
        case("flip", named(FLIP, "/home"))
        case("subresource", subresources)
        case("legit", goto("/home"))
        case("legit_redirect", goto("/redirpub"))
        case("hop1", goto("/redir"))
        case("hop2", goto("/chain"))
        case("hop3", goto("/chain3"))
        case("loop", goto("/loop"))
        case("cookie", cookie)
        case("form", form)
        browser.close()
    g._check_ip = real_check
    print(json.dumps(out, sort_keys=True))
    return 0


if __name__ == "__main__":
    sys.exit(main())
