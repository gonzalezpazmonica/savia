#!/usr/bin/env python3
"""Proxy CONNECT local que fija la IP validada de cada conexión del navegador.

Validar una URL y conectar después deja hueco a un DNS rebinding: quien conecta
vuelve a resolver el nombre. Aquí resuelve y conecta el mismo código: cada
`CONNECT host:puerto` se resuelve una sola vez, todas las IP se validan y el
socket se abre contra la IP validada, sin volver a resolver. El TLS va extremo
a extremo (el proxy no lo ve), así que certificado y SNI siguen siendo los del
nombre. Solo CONNECT: http plano se rechaza. Cualquier fallo cierra.
"""
import logging
import selectors
import socket
import socketserver
import threading

log = logging.getLogger(__name__)

HEADER_LIMIT = 16384
TIMEOUT = 30


def _split_authority(authority):
    """('host', puerto) de `host:puerto` o `[ipv6]:puerto`; ValueError si no."""
    host, sep, port = authority.rpartition(":")
    if not sep or not port.isdigit() or not 0 < int(port) < 65536:
        raise ValueError("destino CONNECT sin puerto válido")
    if host.startswith("[") and host.endswith("]"):
        host = host[1:-1]
    elif ":" in host:
        raise ValueError("IPv6 sin corchetes")
    if not host:
        raise ValueError("destino CONNECT sin host")
    return host, int(port)


def _dial(addresses):
    """Conecta a la primera dirección ya validada que responda (sin DNS)."""
    error = OSError("sin direcciones")
    for family, kind, proto, _, sockaddr in addresses:
        sock = None
        try:
            sock = socket.socket(family, kind, proto)
            sock.settimeout(TIMEOUT)
            sock.connect(sockaddr)
            return sock
        except OSError as exc:
            error = exc
            if sock is not None:
                sock.close()
    raise error


def _relay(a, b):
    """Copia en ambos sentidos hasta que los dos extremos cierran."""
    with selectors.DefaultSelector() as sel:
        sel.register(a, selectors.EVENT_READ, b)
        sel.register(b, selectors.EVENT_READ, a)
        while sel.get_map():
            for key, _ in sel.select():
                data = key.fileobj.recv(65536)
                if data:
                    key.data.sendall(data)
                else:
                    sel.unregister(key.fileobj)
                    key.data.shutdown(socket.SHUT_WR)


class _Handler(socketserver.BaseRequestHandler):
    def handle(self):
        client = self.request
        upstream = None
        try:
            client.settimeout(TIMEOUT)
            buf = b""
            while b"\r\n\r\n" not in buf:
                chunk = client.recv(4096)
                if not chunk or len(buf) + len(chunk) > HEADER_LIMIT:
                    return
                buf += chunk
            head, _, rest = buf.partition(b"\r\n\r\n")
            try:
                method, authority, _ = head.split(b"\r\n")[0].decode("ascii").split(" ")
                if method != "CONNECT":
                    raise ValueError("solo CONNECT")
                addresses = self.server.resolve(*_split_authority(authority))
            except ValueError as exc:
                log.warning("conexión bloqueada: %s", exc)
                client.sendall(b"HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
                return
            upstream = _dial(addresses)
            client.sendall(b"HTTP/1.1 200 Connection Established\r\n\r\n")
            client.settimeout(None)
            upstream.settimeout(None)
            if rest:
                upstream.sendall(rest)
            _relay(client, upstream)
        except OSError as exc:  # destino caído o extremo cerrado: se corta
            log.debug("túnel cerrado: %s", type(exc).__name__)
        finally:
            if upstream is not None:
                upstream.close()


class PinningProxy(socketserver.ThreadingTCPServer):
    """Escucha en loopback, puerto efímero.

    `resolve(host, puerto)` devuelve tuplas de getaddrinfo ya validadas o lanza
    ValueError; el proxy solo conecta a esas direcciones.
    """

    daemon_threads = True

    def __init__(self, resolve):
        super().__init__(("127.0.0.1", 0), _Handler)
        self.resolve = resolve
        threading.Thread(target=self.serve_forever, daemon=True).start()

    @property
    def url(self):
        return "http://%s:%d" % self.server_address
