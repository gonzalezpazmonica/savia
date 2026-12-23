#!/usr/bin/env python3
"""Sonda de scripts/a2a-server.py: lo arranca en 127.0.0.1 y lo ejercita.

Uso: a2a_probe.py <servidor.py> <caso>. Sale con 0 solo si el caso se cumple.
"""
import importlib.util
import json
import os
import socket
import subprocess
import sys
import threading
import time
from http.server import HTTPServer

HOST = "127.0.0.1"
NORMAL = json.dumps(
    {"jsonrpc": "2.0", "id": 7, "method": "tasks/send", "params": {"skill": "situacion.query"}}
).encode()


def free_port():
    with socket.socket() as s:
        s.bind((HOST, 0))
        return s.getsockname()[1]


def start(server, env_extra):
    port = free_port()
    proc = subprocess.Popen(
        [sys.executable, server, "--host", HOST, "--port", str(port)],
        env={**os.environ, **env_extra},
        stdout=subprocess.DEVNULL,
    )
    limit = time.monotonic() + 5
    while time.monotonic() < limit:
        if proc.poll() is not None:
            sys.exit(f"FALLO: el servidor no arranca (salida {proc.returncode})")
        try:
            socket.create_connection((HOST, port), timeout=1).close()
            return proc, port
        except OSError:
            time.sleep(0.05)
    proc.kill()
    sys.exit("FALLO: el servidor no escucha tras 5 s")


def exchange(port, raw, timeout=4):
    """Envía `raw` sin cerrar la escritura y devuelve la respuesta completa."""
    with socket.create_connection((HOST, port), timeout=timeout) as s:
        s.sendall(raw)
        data = b""
        try:
            while chunk := s.recv(4096):
                data += chunk
        except socket.timeout:
            sys.exit(f"FALLO: sin respuesta completa en {timeout} s")
        return data


def request(body, length_headers):
    head = "POST / HTTP/1.1\r\nHost: x\r\nContent-Type: application/json\r\n"
    head += "".join(f"Content-Length: {v}\r\n" for v in length_headers)
    return head.encode("latin-1") + b"\r\n" + body


def parse(data):
    if not data:
        sys.exit("FALLO: conexión cerrada sin respuesta")
    head, _, body = data.partition(b"\r\n\r\n")
    return int(head.split()[1]), head.decode("latin-1"), body


def check_normal(port):
    status, head, body = parse(exchange(port, request(NORMAL, [len(NORMAL)])))
    reply = json.loads(body)
    assert status == 200, status
    assert "Content-Type: application/json" in head, head
    assert reply["jsonrpc"] == "2.0" and reply["id"] == 7, reply
    assert reply["result"]["status"] == "submitted", reply
    assert reply["result"]["skill"] == "situacion.query", reply


def check_rejected(port, length_headers, expected):
    # Solo cabeceras: si el rechazo esperase al cuerpo, no llegaría respuesta.
    status, _, body = parse(exchange(port, request(b"", length_headers)))
    assert status == expected, f"HTTP {status}, se esperaba {expected}"
    assert json.loads(body)["error"]["code"] == -32600, body


def drip(sock, stop):
    while not stop.wait(0.2):
        try:
            sock.sendall(b"a")
        except OSError:
            return


def check_slow(port, prefix, dripping):
    """Una conexión lenta no puede retener el servidor más que el tiempo máximo."""
    slow = socket.create_connection((HOST, port), timeout=4)
    stop = threading.Event()
    slow.sendall(prefix)
    if dripping:
        threading.Thread(target=drip, args=(slow, stop), daemon=True).start()
    try:
        time.sleep(0.2)
        check_normal(port)
    finally:
        stop.set()
        slow.close()


def check_short_body(port):
    """El cliente cierra la escritura antes de completar el cuerpo: no se procesa."""
    with socket.create_connection((HOST, port), timeout=4) as s:
        s.sendall(request(NORMAL, [len(NORMAL) + 10]))
        s.shutdown(socket.SHUT_WR)
        data = b""
        while chunk := s.recv(4096):
            data += chunk
    status, _, body = parse(data)
    assert status == 400, f"HTTP {status}, se esperaba 400"
    assert "result" not in json.loads(body), body


def check_chunked(port):
    raw = b"POST / HTTP/1.1\r\nHost: x\r\nTransfer-Encoding: chunked\r\n\r\n"
    status, _, body = parse(exchange(port, raw))
    assert status == 411, f"HTTP {status}, se esperaba 411"
    assert json.loads(body)["error"]["code"] == -32600, body


def check_headers_status(port):
    status, _, body = parse(exchange(port, b"POST / HTTP/1.1\r\nHost: x\r\n"))
    assert status == 408, f"HTTP {status}, se esperaba 408"
    assert "result" not in json.loads(body), body


def check_large_sent(port):
    """El cliente envía el cuerpo entero antes de leer y aun así recibe el 413."""
    body = b" " * (20 * 1024 * 1024)
    try:
        data = exchange(port, request(body, [len(body)]), timeout=8)
    except OSError as e:
        sys.exit(f"FALLO: el cliente no llega a ver el 413 ({type(e).__name__})")
    status, _, reply = parse(data)
    assert status == 413, f"HTTP {status}, se esperaba 413"
    assert json.loads(reply)["error"]["code"] == -32600, reply


def check_after_rejection(port, dripping):
    """Descartar el cuerpo rechazado no puede retener el servidor."""
    check_slow(port, request(b"", [1024 * 1024 + 1]), dripping)


CASES = {
    "normal": check_normal,
    "cl-exact-limit": lambda p: check_exact_limit(p),
    "cl-absent": lambda p: check_rejected(p, [], 411),
    "cl-repeated": lambda p: check_rejected(p, [2, 2], 400),
    "cl-negative": lambda p: check_rejected(p, ["-1"], 400),
    "cl-text": lambda p: check_rejected(p, ["abc"], 400),
    "cl-empty": lambda p: check_rejected(p, [""], 400),
    "cl-plus": lambda p: check_rejected(p, ["+5"], 400),
    "cl-superscript": lambda p: check_rejected(p, ["\u00b2"], 400),
    "cl-over-limit": lambda p: check_rejected(p, [1024 * 1024 + 1], 413),
    "cl-huge": lambda p: check_rejected(p, ["9" * 5000], 413),
    "slow-body": lambda p: check_slow(p, request(b"", [1000]), True),
    "slow-headers": lambda p: check_slow(p, b"POST / HTTP/1.1\r\nX-Slow: ", True),
    "slow-idle": lambda p: check_slow(p, b"", False),
    "slow-status": lambda p: check_timeout_status(p),
    "slow-headers-status": check_headers_status,
    "short-body": check_short_body,
    "cl-chunked": check_chunked,
    "cl-over-limit-sent": check_large_sent,
    # Plazo de 30 s: solo pasa si el silencio tras el rechazo suelta la conexión.
    "mute-after-413": lambda p: check_after_rejection(p, False),
    "slow-after-413": lambda p: check_after_rejection(p, True),
}


def check_exact_limit(port):
    body = NORMAL + b" " * (1024 * 1024 - len(NORMAL))
    status, _, reply = parse(exchange(port, request(body, [len(body)])))
    assert status == 200 and json.loads(reply)["result"]["status"] == "submitted", reply


def check_timeout_status(port):
    """Un cuerpo incompleto recibe 408 y no se procesa, aunque sea JSON válido."""
    status, _, body = parse(exchange(port, request(NORMAL, [len(NORMAL) + 10])))
    assert status == 408, f"HTTP {status}, se esperaba 408"
    assert "result" not in json.loads(body), body


def forced_order(server, after_setup, delay):
    """Cabeceras sin terminar con el servidor en este proceso, para fijar qué vence antes."""
    spec = importlib.util.spec_from_file_location("a2a", server)
    a2a = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(a2a)

    class Forced(a2a.A2AHandler):
        read_timeout = 0.5

        def setup(self):
            super().setup()
            after_setup(self)

    httpd = HTTPServer((HOST, 0), Forced)
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    try:
        with socket.create_connection((HOST, httpd.server_port), timeout=4) as s:
            s.sendall(b"POST / HTTP/1.1\r\nHost: x\r\n")
            time.sleep(delay)
            data = b""
            while chunk := s.recv(4096):
                data += chunk
    finally:
        httpd.shutdown()
        httpd.server_close()
    status, _, body = parse(data)
    assert status == 408, f"HTTP {status}, se esperaba 408"
    assert "result" not in json.loads(body), body


IN_PROCESS = {
    # El timeout del socket vence mucho antes que el plazo total.
    "socket-timeout-first": lambda s: forced_order(s, lambda h: h.connection.settimeout(0.05), 0),
    # El plazo vence antes de la primera lectura, con los datos ya recibidos.
    "deadline-before-read": lambda s: forced_order(s, lambda h: time.sleep(0.8), 0),
}


def main():
    server, case = sys.argv[1], sys.argv[2]
    if case in IN_PROCESS:
        IN_PROCESS[case](server)
        print(f"OK {case}")
        return
    # Casos de lentitud: plazo corto. El resto: largo, para que un rechazo
    # no pueda deberse al plazo y solo pase si se decide sin esperar al cuerpo.
    env = {"A2A_READ_TIMEOUT": "1" if case.startswith("slow") else "30"}
    proc, port = start(server, env)
    try:
        CASES[case](port)
        if proc.poll() is not None:
            sys.exit("FALLO: el servidor ha terminado durante el caso")
    finally:
        proc.kill()
        proc.wait()
    print(f"OK {case}")


if __name__ == "__main__":
    main()
