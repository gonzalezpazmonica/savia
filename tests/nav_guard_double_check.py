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
from urllib.parse import urljoin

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
    PUB1 + "/p": (307, {"location": PUB2 + "/q"}, ""),
    PUB2 + "/q": (200, {"content-type": "text/html"}, "GOT"),
    PUB1 + "/ps": (307, {"location": PUB1 + "/qs"}, ""),
    PUB1 + "/qs": (200, {"content-type": "text/html"}, "SAME"),
    PUB1 + "/pc": (307, {"location": PUB1 + "/qc"}, ""),
    PUB1 + "/qc": (200, {"content-type": "text/html", "content-security-policy": "script-src 'self'"}, "CSP"),
    PUB1 + "/pu": (307, {"location": PUB1 + "/qu"}, ""),
    PUB1 + "/qu": (200, {"content-type": "text/html", "content-security-policy": "default-src 'self'; script-src 'self' 'unsafe-inline'"}, "UNSAFE"),
    PUB1 + "/pn": (307, {"location": PUB1 + "/qn"}, ""),
    PUB1 + "/qn": (200, {"content-type": "text/html", "content-security-policy": "script-src 'unsafe-inline' 'nonce-abc'"}, "NONCE"),
    PUB1 + "/pm": (307, {"location": PUB1 + "/qm"}, ""),
    PUB1 + "/qm": (200, {"content-type": "text/html"}, '<meta http-equiv="Content-Security-Policy" content="script-src \'none\'">M'),
    PUB1 + "/pj": (307, {"location": PUB1 + "/qj"}, ""),
    PUB1 + "/qj": (200, {"content-type": "application/json"}, "{}"),
    PUB1 + "/pp": (308, {"location": PUB2 + "/pq"}, ""),
    PUB2 + "/pq": (307, {"location": PRIV + "/x"}, ""),
}
fetched = []  # (url, metodo, cuerpo) de cada fetch de la guarda
connected = []  # toda conexión real a un servidor, venga o no de la guarda
state = {"url": "about:blank", "body": ""}
FRAME = object()


class Req:
    def __init__(self, url, method="GET", post_data=None):
        self.url = url
        self.frame = FRAME
        self.method = method
        self.post_data = post_data
        self.headers = {}

    def is_navigation_request(self):
        return True


class Resp:
    def __init__(self, status, headers, body):
        self.status, self.headers, self.body_text = status, headers, body

    def body(self):
        return self.body_text.encode()


class Route:
    def __init__(self, url, method="GET", post_data=None):
        self.request = Req(url, method, post_data)

    def fetch(self, url=None, method=None, post_data=None, **kw):
        assert kw.get("max_redirects") == 0, "fetch no puede seguir redirecciones"
        url = url or self.request.url
        method = method or self.request.method
        post_data = post_data if post_data is not None else self.request.post_data
        connected.append(url)
        fetched.append((url, method, post_data))
        status, headers, body = NET[url]
        return Resp(status, headers, body)

    def continue_(self, **kw):
        browser_follow(self.request.url)  # el navegador conecta y sigue solo

    def abort(self, code="failed"):
        state["url"] = "blocked"

    def fulfill(self, response=None, status=None, headers=None, body=None, content_type=None, **kw):
        if response is not None:
            status, headers = response.status, response.headers
            body = body if body is not None else response.body_text  # como Playwright: body anula el de response
        body = body.decode() if isinstance(body, bytes) else (body or "")
        headers = {str(k).lower(): v for k, v in dict(headers or {}).items()}
        if 300 <= int(status) < 400 and headers.get("location"):
            browser_follow(headers["location"])  # SIN pasar por el handler
            return
        m = re.search(r"history\.replaceState\(null,'',(\".*?\")\)", body)
        if m:  # la página fija la URL destino (mismo origen) antes de renderizar
            state["url"], state["body"] = urljoin(self.request.url, json.loads(m.group(1))), body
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


def navigate(url, method="GET", post_data=None):
    g.route_handler(Route(url, method, post_data))


def fake_check(addr):
    if str(addr).startswith(f"{A}."):
        raise ValueError("privada")


g._check_ip = fake_check
for name, start, method, data in (
    ("chain", PUB1 + "/a", "GET", None),
    ("legit", PUB1 + "/legit", "GET", None),
    ("post307", PUB1 + "/p", "POST", "a=1"),
    ("post307_same", PUB1 + "/ps", "POST", "a=1"),
    ("post307_csp", PUB1 + "/pc", "POST", "a=1"),
    ("post307_unsafe", PUB1 + "/pu", "POST", "a=1"),
    ("post307_nonce", PUB1 + "/pn", "POST", "a=1"),
    ("post307_meta", PUB1 + "/pm", "POST", "a=1"),
    ("post307_json", PUB1 + "/pj", "POST", "a=1"),
    ("post308_priv", PUB1 + "/pp", "POST", "a=1"),
):
    connected.clear()
    fetched.clear()
    state.update(url="about:blank", body="")
    navigate(start, method, data)
    print(json.dumps({"case": name, "priv": [u for u in connected if u.startswith(PRIV)],
                      "url": state["url"], "body": state["body"],
                      "last": list(fetched[-1][1:]) if fetched else None}))
