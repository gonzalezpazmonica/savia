"""SE-560 S2 — única salida de red de la revisora aislada (D3).

La revisora corre sin red. El harness abre fuera un proxy CONNECT en un socket Unix, que solo
acepta los destinos de la API de esa revisora; dentro, `BRIDGE` lo publica en la interfaz local
y arranca la revisora con HTTPS_PROXY apuntando a él. El proxy del anfitrión, si lo hay, se usa
desde fuera: ni su dirección ni su credencial cruzan.
"""
import base64, os, socket, socketserver, tempfile, threading
from contextlib import contextmanager, suppress
from urllib.parse import unquote, urlsplit
from urllib.request import getproxies, proxy_bypass

HOSTS = {"claude": ("api.anthropic.com", "platform.claude.com", "console.anthropic.com"),
         "codex": ("api.openai.com", "chatgpt.com", "auth.openai.com")}
INSIDE = "/egress"  # dónde se monta dentro la carpeta del socket
TIMEOUT = 30

# Se ejecuta DENTRO con `python3 -I -S -c`: el repo no existe allí.
BRIDGE = r'''
import os, socket, sys, threading
def pump(a, b):
    try:
        while True:
            data = a.recv(65536)
            if not data:
                break
            b.sendall(data)
        b.shutdown(socket.SHUT_WR)
    except OSError:
        pass
srv = socket.create_server(("127.0.0.1", 0))
parent = os.getpid()
if os.fork() == 0:
    null = os.open(os.devnull, os.O_RDWR)
    for fd in (0, 1, 2):
        os.dup2(null, fd)
    srv.settimeout(1)
    while os.getppid() == parent:
        try:
            c, _ = srv.accept()
        except TimeoutError:
            continue
        c.settimeout(None)
        u = socket.socket(socket.AF_UNIX)
        u.connect("/egress/s")
        threading.Thread(target=pump, args=(c, u), daemon=True).start()
        threading.Thread(target=pump, args=(u, c), daemon=True).start()
    os._exit(0)
url = "http://127.0.0.1:%d" % srv.getsockname()[1]
for name in ("HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy"):
    os.environ[name] = url
os.execv(sys.argv[1], sys.argv[1:])
'''


def allowed(reviewer):
    """{(host, puerto)} a los que puede salir. Una ANTHROPIC_BASE_URL sin https no abre nada."""
    hosts = {(h, 443) for h in HOSTS[reviewer]}
    base = urlsplit(os.environ.get("ANTHROPIC_BASE_URL", ""))
    if reviewer == "claude" and base.scheme == "https" and base.hostname:
        hosts.add((base.hostname, base.port or 443))
    return hosts


def read_head(sock):
    data = b""
    while b"\r\n\r\n" not in data and len(data) < 8192:
        chunk = sock.recv(1024)
        if not chunk:
            break
        data += chunk
    return data.partition(b"\r\n\r\n")


def upstream(host, port):
    """(socket, bytes ya leídos) hacia el destino, por el proxy del anfitrión si lo hay."""
    proxy = getproxies().get("https")
    if not proxy or proxy_bypass(f"{host}:{port}"):
        return socket.create_connection((host, port), TIMEOUT), b""
    u = urlsplit(proxy if "://" in proxy else "http://" + proxy)
    if u.scheme != "http":
        raise OSError("proxy del anfitrión no soportado")
    auth = ""
    if u.username:
        pair = f"{unquote(u.username)}:{unquote(u.password or '')}".encode()
        auth = f"Proxy-Authorization: Basic {base64.b64encode(pair).decode()}\r\n"
    s = socket.create_connection((u.hostname, u.port or 80), TIMEOUT)
    s.sendall(f"CONNECT {host}:{port} HTTP/1.1\r\nHost: {host}:{port}\r\n{auth}\r\n".encode())
    head, _, rest = read_head(s)
    if head.split()[1:2] != [b"200"]:
        s.close()
        raise OSError("el proxy del anfitrión rechaza el destino")
    return s, rest


def pump(a, b):
    try:
        while data := a.recv(65536):
            b.sendall(data)
        b.shutdown(socket.SHUT_WR)
    except OSError:
        pass


class Connect(socketserver.BaseRequestHandler):
    def reply(self, status):
        with suppress(OSError):
            self.request.sendall(f"HTTP/1.1 {status}\r\n\r\n".encode())

    def handle(self):
        self.request.settimeout(TIMEOUT)
        try:
            head, end, early = read_head(self.request)
            method, target = head.decode("ascii").split()[:2]
            host, port = target.rsplit(":", 1)
            destination = (host.lower(), int(port))
        except (OSError, ValueError):
            return self.reply("403 Forbidden")
        if not end or method != "CONNECT" or destination not in self.server.allowed:
            return self.reply("403 Forbidden")
        try:
            remote, rest = upstream(*destination)
        except (OSError, ValueError):
            return self.reply("502 Bad Gateway")
        with remote:
            self.request.settimeout(None)
            remote.settimeout(None)
            self.reply("200 Connection established")
            with suppress(OSError):
                remote.sendall(early)
                self.request.sendall(rest)
            back = threading.Thread(target=pump, args=(remote, self.request), daemon=True)
            back.start()
            pump(self.request, remote)
            back.join()


class Server(socketserver.ThreadingUnixStreamServer):
    daemon_threads = True


@contextmanager
def egress(reviewer):
    """Carpeta con el socket `s` del proxy mientras dura el bloque."""
    # En /tmp: la ruta de un socket Unix no admite más de ~107 bytes.
    with tempfile.TemporaryDirectory(prefix="rg-egress-", dir="/tmp") as folder:
        with Server(f"{folder}/s", Connect) as server:
            server.allowed = allowed(reviewer)
            threading.Thread(target=server.serve_forever, args=(0.02,), daemon=True).start()
            try:
                yield folder
            finally:
                server.shutdown()
