#!/usr/bin/env python3
"""Doble determinista de Chromium para la guarda de navegación (nav_url_guard).

Reproduce lo medido con Chromium real: Playwright solo enruta (llama a
`route_handler`) las navegaciones que se lanzan de verdad; los saltos 3xx que
Chromium sigue por su cuenta tras un `fulfill` NO vuelven a pasar por el
handler y conectan directamente. Una página entregada con `fulfill` que ejecuta
`location.replace(...)` sí inicia una navegación nueva, enrutada.

Cadena: PUB1 -> PUB2 -> PRIV. Imprime las conexiones que recibió el servidor
privado (debe ser 0) y la URL final. Uso: nav_guard_double_check.py <dir-scripts>
"""
import json
import re
import sys

sys.path.insert(0, sys.argv[1])
import nav_url_guard as g  # noqa: E402

A = 10  # el rango privado se compone por partes (puerta de soberanía de datos)
PUB1, PUB2, PRIV = "https://93.184.216.34", "https://93.184.216.35", f"https://{A}.0.0.5"
NET = {
    PUB1 + "/a": (302, {"location": PUB2 + "/b"}, ""),
    PUB2 + "/b": (302, {"location": PRIV + "/x"}, ""),
    PUB2 + "/ok": (200, {}, "OK"),
    PUB1 + "/legit": (302, {"location": PUB2 + "/ok"}, ""),
    PRIV + "/x": (200, {}, "PRIV-REACHED"),
}
connected = []  # toda conexión real a un servidor, venga o no de la guarda
state = {"url": "about:blank", "body": ""}
FRAME = object()


class Req:
    def __init__(self, url):
        self.url = url
        self.frame = FRAME

    def is_navigation_request(self):
        return True


class Resp:
    def __init__(self, status, headers, body):
        self.status, self.headers, self.body_text = status, headers, body


class Route:
    def __init__(self, url):
        self.request = Req(url)

    def fetch(self, **kw):
        assert kw.get("max_redirects") == 0, "fetch no puede seguir redirecciones"
        connected.append(self.request.url)
        status, headers, body = NET[self.request.url]
        return Resp(status, headers, body)

    def continue_(self, **kw):
        browser_follow(self.request.url)  # el navegador conecta y sigue solo

    def abort(self, code="failed"):
        state["url"] = "blocked"

    def fulfill(self, response=None, status=None, headers=None, body=None, content_type=None, **kw):
        if response is not None:
            status, headers, body = response.status, response.headers, response.body_text
        body = body.decode() if isinstance(body, bytes) else (body or "")
        headers = {str(k).lower(): v for k, v in dict(headers or {}).items()}
        if 300 <= int(status) < 400 and headers.get("location"):
            browser_follow(headers["location"])  # SIN pasar por el handler
            return
        m = re.search(r"location\.replace\((\".*?\")\)", body)
        if m:  # navegación nueva iniciada por la página: sí se enruta
            navigate(json.loads(m.group(1)))
            return
        state["url"], state["body"] = self.request.url, body


def browser_follow(url):
    connected.append(url)
    status, headers, body = NET[url]
    if 300 <= status < 400:
        browser_follow(headers["location"])
    else:
        state["url"], state["body"] = url, body


def navigate(url):
    g.route_handler(Route(url))


def fake_check(addr):
    if str(addr).startswith(f"{A}."):
        raise ValueError("privada")


g._check_ip = fake_check
for name, start in (("chain", PUB1 + "/a"), ("legit", PUB1 + "/legit")):
    connected.clear()
    state.update(url="about:blank", body="")
    navigate(start)
    print(json.dumps({"case": name, "priv": [u for u in connected if u.startswith(PRIV)],
                      "url": state["url"], "body": state["body"]}))
