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
from urllib.parse import urlsplit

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
    """Handler Playwright: valida cada navegación (y redirección) en el navegador."""
    request = route.request
    try:
        if request.is_navigation_request():
            scheme = urlsplit(request.url).scheme.lower()
            if scheme not in ("about", "blob", "data"):
                validate_nav_url(request.url, strict=True)
    except ValueError:
        route.abort("blockedbyclient")
        return
    route.continue_()


def response_handler(response):
    """Verifica la IP realmente usada por Chromium (cierra la carrera DNS).

    `route_handler` resuelve el host por su cuenta y Chromium lo vuelve a
    resolver: una segunda respuesta DNS podría apuntar a una IP privada.
    Aquí se comprueba `server_addr()` de la conexión real; si no es pública
    (o no se puede conocer), la página se vacía y la respuesta no se entrega.
    Devuelve True si la respuesta es aceptable.
    """
    try:
        request = response.request
        if not request.is_navigation_request():
            return True
        if urlsplit(request.url).scheme.lower() in ("about", "blob", "data"):
            return True
        addr = response.server_addr()
        if not addr or not addr.get("ipAddress"):
            raise ValueError("IP de conexión desconocida")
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
