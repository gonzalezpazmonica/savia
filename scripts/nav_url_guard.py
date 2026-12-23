#!/usr/bin/env python3
"""Filtro de URLs de navegación del browser daemon (auditoría bc04e00, P2).

Solo https hacia destinos públicos: sin file://, sin credenciales embebidas,
sin localhost, IP privadas/loopback/link-local ni nombres que resuelvan a ellas.

La validación de configuración al arrancar y la guarda de
navegación fallan cerrado ante nombres que no resuelven; la guarda de
navegación (`install_route_guard`) es estricta y falla cerrado: cada
navegación se valida antes de conectar y un DNS no verificable la bloquea. Las
redirecciones no las sigue Chromium: el handler obtiene cada salto sin seguir
redirecciones, valida su `Location` y relanza la navegación para que el salto
siguiente vuelva a entrar por el handler.

Esa validación no fija la conexión. La fija el proxy local de
`pinned_launch_options` (`nav_pin_proxy`): todo lo que conecta el navegador,
`route.fetch` y subrecursos incluidos, sale por él, que resuelve una vez, valida
y conecta a la IP validada (sin hueco para DNS rebinding). El navegador hay que
lanzarlo con esas opciones; sin ellas la guarda no cubre el rebinding.
"""
import html
import ipaddress
import json
import logging
import re
import socket
from urllib.parse import urljoin, urlsplit

from nav_pin_proxy import PinningProxy

DEFAULT_URLS = {
    "mail_url": "https://outlook.office365.com/mail/inbox",
    "calendar_url": "https://outlook.office365.com/calendar/view/day",
    "teams_url": "https://teams.microsoft.com/v2/chat",
}


def _check_ip(addr):
    ip = ipaddress.ip_address(addr)
    if getattr(ip, "ipv4_mapped", None):
        ip = ip.ipv4_mapped
    if not ip.is_global:
        raise ValueError(f"destino no público: {addr}")


def resolve_public(host, port=None):
    """Direcciones (tuplas de getaddrinfo) de un host público; ValueError si no.

    Basta una dirección no pública para rechazar el host entero.
    """
    name = host.rstrip(".").lower()
    if name == "localhost" or name.endswith((".localhost", ".local", ".internal")):
        raise ValueError(f"host local no permitido: {name}")
    try:
        infos = socket.getaddrinfo(name, port, type=socket.SOCK_STREAM)
    except (OSError, UnicodeError) as exc:
        # Fail-closed también en configuración: un destino sin verificar
        # no se acepta (sin red el daemon no arranca).
        raise ValueError(f"host no resoluble, destino sin verificar: {name}") from exc
    if not infos:
        raise ValueError(f"host sin direcciones, destino sin verificar: {name}")
    for info in infos:
        _check_ip(info[4][0].split("%")[0])
    return infos


def validate_nav_url(url, strict=False):
    """Devuelve url si es https hacia un host público; ValueError si no.

    Un host que no resuelve se rechaza siempre (fail-closed); `strict` se
    conserva por compatibilidad de firma.
    """
    if not isinstance(url, str):
        raise ValueError("URL no es texto")
    parts = urlsplit(url.strip())
    if parts.scheme.lower() != "https":
        raise ValueError(f"solo https permitido: {parts.scheme or 'sin esquema'}")
    if parts.username or parts.password:
        raise ValueError("credenciales embebidas no permitidas")
    host = (parts.hostname or "").rstrip(".").lower()
    if not host:
        raise ValueError("URL sin host")
    # El navegador normaliza el host (WHATWG: %31%32%37 -> 127, ancho completo
    # -> ASCII); aquí no se interpreta nada: solo nombres ASCII simples.
    if "%" in host:
        raise ValueError(f"host con codificación porcentual no permitido: {host}")
    try:
        host = host.encode("idna").decode("ascii").lower()
    except UnicodeError as exc:
        raise ValueError(f"host no normalizable: {host}") from exc
    if not all(c.isalnum() or c in "-._:" for c in host):
        raise ValueError(f"host con caracteres no permitidos: {host}")
    try:
        ipaddress.ip_address(host)
    except ValueError:
        resolve_public(host)
    else:
        _check_ip(host)
    return url


log = logging.getLogger(__name__)

MAX_REDIRECTS = 10
_proxies = []  # proxies de fijación de IP vivos (uno por proceso)
_hops = {}  # frame -> redirecciones seguidas en la navegación en curso


def _origin(url):
    p = urlsplit(url)
    return (p.scheme.lower(), (p.hostname or "").lower(), p.port or 443)


def _bridge_page(dest):
    """Página mínima que relanza la navegación al destino ya validado."""
    url = html.escape(dest, quote=True)
    js = json.dumps(dest).replace("<", "\\u003c")
    return (
        "<!doctype html><script>location.replace(" + js + ")</script>"
        '<noscript><meta http-equiv="refresh" content="0;url=' + url + '"></noscript>'
    )


def _csp_blocks_inline_script(header, body):
    """True si alguna CSP (cabecera o <meta>) puede impedir un script inline.

    Conservador: ante una política que no se sabe interpretar, bloquea. Una
    política deja pasar el script inline solo si la directiva efectiva
    (script-src-elem, script-src o default-src) no existe, o contiene
    'unsafe-inline' sin nonce, hash ni 'strict-dynamic' (que lo anulan).
    """
    policies = []
    if header:
        policies += str(header).split(",")
    for tag in re.findall(rb"<meta\b[^>]*>", body or b"", re.I):
        if not re.search(rb"http-equiv\s*=\s*[\"']?content-security-policy(?!-report)", tag, re.I):
            continue
        m = re.search(rb"content\s*=\s*(?:\"([^\"]*)\"|'([^']*)')", tag, re.I)
        if not m:
            return True
        policies.append((m.group(1) or m.group(2)).decode("utf-8", "replace"))
    for pol in policies:
        dirs = {}
        for part in pol.split(";"):
            toks = part.split()
            if toks:
                dirs.setdefault(toks[0].lower(), [t.lower() for t in toks[1:]])
        for name in ("script-src-elem", "script-src", "default-src"):
            if name in dirs:
                src = dirs[name]
                if "'unsafe-inline'" not in src or "'strict-dynamic'" in src or any(
                    t.startswith(("'nonce-", "'sha256-", "'sha384-", "'sha512-")) for t in src
                ):
                    return True
                break
    return False


def route_handler(route):
    """Handler Playwright: ningún salto de una redirección conecta sin validarse.

    Playwright solo llama al handler con las navegaciones que lanza de verdad;
    los saltos 3xx que Chromium sigue por su cuenta tras un `fulfill` (o un
    `continue_`) NO vuelven a pasar por él y conectan directamente. Por eso el
    handler nunca entrega un 3xx: obtiene la respuesta con
    `route.fetch(max_redirects=0)` y, si es una redirección, valida el
    `Location` (estricto) y entrega una página puente que relanza la navegación
    a ese destino. Esa navegación nueva sí entra por este handler, de modo que
    cada salto se valida antes de conectar. Tope de `MAX_REDIRECTS` saltos.
    Las redirecciones 307/308 de un método distinto de GET/HEAD las sigue el
    propio handler con `route.fetch(url=destino)` (conserva método y cuerpo),
    validando cada salto con el mismo tope. Cualquier fallo aborta
    (fail-closed).
    """
    request = route.request
    try:
        if not request.is_navigation_request():
            route.continue_()
            return
        if urlsplit(request.url).scheme.lower() in ("about", "blob", "data"):
            route.continue_()
            return
        validate_nav_url(request.url, strict=True)
        response = route.fetch(max_redirects=0)
        frame = getattr(request, "frame", None)
        method = str(getattr(request, "method", "GET")).upper()
        cur = request.url
        # 307/308 con método no seguro: la página puente no conserva método ni
        # cuerpo, así que el handler sigue esos saltos él mismo, validando cada
        # `Location` antes de conectar y sin enviar cookies ni credenciales
        # de la petición original a otro origen.
        while (
            method not in ("GET", "HEAD")
            and int(response.status) in (307, 308)
        ):
            location = {str(k).lower(): v for k, v in dict(response.headers).items()}.get("location")
            if not location:
                raise ValueError("redirección sin Location")
            dest = urljoin(cur, str(location))
            validate_nav_url(dest, strict=True)
            _hops[frame] = _hops.get(frame, 0) + 1
            if _hops[frame] > MAX_REDIRECTS:
                raise ValueError("demasiadas redirecciones")
            kw = {"url": dest, "max_redirects": 0}
            if _origin(dest) != _origin(cur):
                kw["headers"] = {
                    k: v for k, v in dict(getattr(request, "headers", {}) or {}).items()
                    if str(k).lower() not in ("cookie", "authorization", "proxy-authorization")
                }
            response = route.fetch(**kw)
            cur = dest
        if 300 <= int(response.status) < 400:
            headers = {str(k).lower(): v for k, v in dict(response.headers).items()}
            location = headers.get("location")
            if not location:
                raise ValueError("redirección sin Location")
            dest = urljoin(cur, str(location))
            validate_nav_url(dest, strict=True)
            _hops[frame] = _hops.get(frame, 0) + 1
            if _hops[frame] > MAX_REDIRECTS:
                raise ValueError("demasiadas redirecciones")
            route.fulfill(status=200, content_type="text/html; charset=utf-8", body=_bridge_page(dest))
            return
        _hops.pop(frame, None)
        if cur != request.url:
            # Seguido un 307/308: fulfill entrega la respuesta bajo la URL
            # original y Chromium no puede mostrar otra. Mismo origen y HTML:
            # se fija la URL destino con history.replaceState; cualquier otro
            # caso se bloquea (entregarlo bajo el origen original mezclaría
            # orígenes).
            rh = {str(k).lower(): v for k, v in dict(response.headers).items()}
            ctype = rh.get("content-type", "")
            if _origin(cur) != _origin(request.url) or "html" not in str(ctype).lower():
                raise ValueError("redirección 307/308 no representable en la URL original")
            # El script inline que fija la URL lo bloquearía una CSP (cabecera
            # o <meta>): la URL final seguiría siendo la original. Fail-closed.
            raw = response.body()
            if _csp_blocks_inline_script(rh.get("content-security-policy"), raw):
                raise ValueError("redirección 307/308 con CSP: no se puede fijar la URL destino")
            dest = urlsplit(cur)
            rel = dest.path or "/"
            if dest.query:
                rel += "?" + dest.query
            js = json.dumps(rel).replace("<", "\\u003c")
            body = ("<script>history.replaceState(null,''," + js + ")</script>").encode() + raw
            route.fulfill(response=response, body=body)
            return
        route.fulfill(response=response)
    except Exception:  # fail-closed: cualquier duda bloquea
        _hops.pop(getattr(route.request, "frame", None), None)
        try:
            route.abort("blockedbyclient")
        except Exception as exc:  # la petición queda sin resolver: no conecta
            log.warning("no se pudo abortar la navegación bloqueada: %s", type(exc).__name__)


def response_handler(response):
    """Verifica la IP de conexión de Chromium cuando Chromium la conoce.

    No cierra ninguna vía de acceso por sí sola: las navegaciones se entregan
    con `route.fulfill`, que no tiene conexión propia de Chromium, y
    `server_addr()` es None (se acepta; tratarlo como fallo dejaba toda
    navegación en about:blank). Solo actúa en respuestas con conexión de
    Chromium, y llega después de la petición. Si la IP conocida no es pública,
    la página se vacía. La excepción es la dirección del proxy de fijación de
    IP, que ya validó el destino. Devuelve True si la respuesta es aceptable.
    """
    try:
        request = response.request
        if not request.is_navigation_request():
            return True
        if urlsplit(request.url).scheme.lower() in ("about", "blob", "data"):
            return True
        addr = response.server_addr()
        if not addr or not addr.get("ipAddress"):
            return True
        ip = str(addr["ipAddress"]).strip("[]").split("%")[0]
        if any((ip, addr.get("port")) == proxy.server_address for proxy in _proxies):
            return True
        _check_ip(ip)
        return True
    except Exception:  # fail-closed: cualquier duda bloquea
        try:
            response.frame.page.goto("about:blank")
        except Exception as exc:  # el contenido sigue a la vista: se cierra la página
            log.warning("no se pudo vaciar la página, se cierra: %s", type(exc).__name__)
            response.frame.page.close()
        return False


def pinned_launch_options():
    """Opciones de lanzamiento (`proxy`, `args`) que fijan la IP de conexión.

    Arranca el proxy si no lo está. Si el proxy muere, el navegador no conecta
    (fail-closed). El proxy sustituye a cualquier proxy de sistema: no encadena
    con uno corporativo.
    """
    if not _proxies:
        _proxies.append(PinningProxy(resolve_public))
    return {
        "proxy": {"server": _proxies[0].url},
        # WebRTC es la única salida por UDP que no pasa por el proxy.
        "args": ["--force-webrtc-ip-handling-policy=disable_non_proxied_udp"],
    }


def install_route_guard(context):
    """Instala la guarda en un BrowserContext; cubre todas las páginas."""
    context.route("**/*", route_handler)
    context.on("response", response_handler)


def resolve_nav_urls(cfg):
    """(mail, calendar, teams) validadas; ValueError nombra el campo."""
    out = []
    for key, default in DEFAULT_URLS.items():
        try:
            out.append(validate_nav_url(cfg.get(key, default)))
        except ValueError as exc:
            raise ValueError(f"{key} rechazada: {exc}") from exc
    return tuple(out)
