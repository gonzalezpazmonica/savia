#!/usr/bin/env python3
"""Filtro de URLs de navegación del browser daemon (auditoría bc04e00, P2).

Solo https hacia destinos públicos: sin file://, sin credenciales embebidas,
sin localhost, IP privadas/loopback/link-local ni nombres que resuelvan a ellas.

Dos modos: la validación de configuración al arrancar es tolerante con
nombres que no resuelven (sin red no se podría arrancar); la guarda de
navegación (`install_route_guard`) es estricta y falla cerrado: cada petición
de navegación del navegador, incluidas las redirecciones, se valida y un DNS
no verificable la bloquea.
"""
import ipaddress
import socket
from urllib.parse import urljoin, urlsplit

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


def validate_nav_url(url, strict=False):
    """Devuelve url si es https hacia un host público; ValueError si no.

    strict=True: un host que no resuelve se rechaza (fail-closed).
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
    if host == "localhost" or host.endswith((".localhost", ".local", ".internal")):
        raise ValueError(f"host local no permitido: {host}")
    try:
        ipaddress.ip_address(host)
    except ValueError:
        try:
            infos = socket.getaddrinfo(host, None)
        except OSError:
            if strict:
                raise ValueError(f"DNS no verificable: {host}")
            return url  # arranque sin red: el navegador fallará solo
        for info in infos:
            _check_ip(info[4][0].split("%")[0])
    else:
        _check_ip(host)
    return url


def route_handler(route):
    """Handler Playwright: valida cada navegación y sus redirecciones ANTES de conectar.

    Playwright solo llama al handler con la URL inicial; las redirecciones las
    sigue el navegador por su cuenta. Por eso las navegaciones se obtienen aquí
    con `route.fetch(max_redirects=0)`: si la respuesta es una redirección, se
    valida el destino (estricto) y solo entonces se entrega (`fulfill`) para que
    el navegador la siga, volviendo a pasar por este handler. Cualquier fallo
    aborta (fail-closed). `response_handler` queda como segunda comprobación.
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
        if 300 <= int(response.status) < 400:
            headers = {str(k).lower(): v for k, v in dict(response.headers).items()}
            location = headers.get("location")
            if location:
                validate_nav_url(urljoin(request.url, str(location)), strict=True)
        route.fulfill(response=response)
    except Exception:  # fail-closed: cualquier duda bloquea
        try:
            route.abort("blockedbyclient")
        except Exception:
            pass


def response_handler(response):
    """Segunda comprobación: si Chromium conoce la IP de conexión, debe ser pública.

    Las navegaciones se entregan con `route.fulfill`, así que no tienen
    conexión propia de Chromium y `server_addr()` es None: ese caso se acepta
    (el destino ya lo validó `route_handler`); tratarlo como fallo dejaba
    toda navegación en about:blank. Si la IP sí se conoce y no es pública,
    la página se vacía. Devuelve True si la respuesta es aceptable.

    Residuo conocido (DNS rebinding): `route_handler` resuelve el host con
    getaddrinfo y `route.fetch` lo vuelve a resolver en el cliente HTTP de
    Playwright sin que se compruebe esa IP. Un DNS que cambie entre las dos
    resoluciones puede alcanzar un destino privado. No está cerrado; cerrarlo
    exige fijar la IP validada en la conexión y queda como decisión pendiente.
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
        _check_ip(str(addr["ipAddress"]).strip("[]").split("%")[0])
        return True
    except Exception:  # fail-closed: cualquier duda bloquea
        try:
            response.frame.page.goto("about:blank")
        except Exception:
            pass
        return False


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
