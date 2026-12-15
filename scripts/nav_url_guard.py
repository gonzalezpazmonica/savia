#!/usr/bin/env python3
"""Filtro de URLs de navegación del browser daemon (auditoría bc04e00, P2).

Solo https hacia destinos públicos: sin file://, sin credenciales embebidas,
sin localhost, IP privadas/loopback/link-local ni nombres que resuelvan a ellas.

Falla cerrado: un nombre que no resuelve en el momento de validar se rechaza
(un destino sin verificar no se acepta; sin red el daemon no arranca).
Límite conocido: un cambio de DNS posterior (rebinding) o una redirección no
se detectan aquí.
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


def validate_nav_url(url):
    """Devuelve url si es https hacia un host público; ValueError si no."""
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
    if host == "localhost" or host.endswith((".localhost", ".local", ".internal")):
        raise ValueError(f"host local no permitido: {host}")
    try:
        ipaddress.ip_address(host)
    except ValueError:
        try:
            infos = socket.getaddrinfo(host, None)
        except OSError as exc:
            raise ValueError(f"host no resoluble, destino sin verificar: {host}") from exc
        if not infos:
            raise ValueError(f"host sin direcciones, destino sin verificar: {host}")
        for info in infos:
            _check_ip(info[4][0].split("%")[0])
    else:
        _check_ip(host)
    return url


def resolve_nav_urls(cfg):
    """(mail, calendar, teams) validadas; ValueError nombra el campo."""
    out = []
    for key, default in DEFAULT_URLS.items():
        try:
            out.append(validate_nav_url(cfg.get(key, default)))
        except ValueError as exc:
            raise ValueError(f"{key} rechazada: {exc}") from exc
    return tuple(out)
