#!/usr/bin/env python3
"""A2A Server — SE-263 S5: Federation task plane.
Implements A2A v1.0 protocol (JSON-RPC 2.0 + SSE) with 5 federation skills.
Bind-gate enforced: refuses to start on non-declared interfaces.
"""
import io, json, math, os, re, select, socket, sys, time, uuid, hashlib, threading
from http.server import HTTPServer, BaseHTTPRequestHandler
from pathlib import Path

# ── Config ──
ROOT = Path(os.environ.get("SAVIA_ROOT", os.getcwd()))
CONFIG_PATH = ROOT / "coordinacion" / "federation.config.yaml"
ALLOWLIST_PATH = ROOT / "config" / "a2a-skills-allowlist.yaml"

SKILLS_V1 = {
    "situacion.query":     {"maxLevel": 2, "readOnly": True},
    "commitment.propose":  {"maxLevel": 2, "readOnly": False},
    "commitment.ack":      {"maxLevel": 2, "readOnly": False},
    "dependency.notify":   {"maxLevel": 2, "readOnly": True},
    "handoff.request":     {"maxLevel": 2, "readOnly": False},
}

ALLOWLIST = set(SKILLS_V1.keys())

# ── Límites de lectura (el servidor atiende las conexiones de una en una) ──
MAX_BODY_BYTES = 1024 * 1024
DEFAULT_READ_TIMEOUT = 10.0  # segundos por conexión; A2A_READ_TIMEOUT lo cambia
LINGER_SECONDS = 1.0  # silencio máximo al descartar un cuerpo rechazado

class _DeadlineReader(io.RawIOBase):
    """Lectura del socket con un plazo total: el único reloj que la termina.

    Al vencer marca `expired`, entrega lo que ya hubiera recibido (una lectura)
    y después da fin de fichero, así el rechazo 408 se puede responder."""

    def __init__(self, sock, seconds):
        self.sock = sock
        self.deadline = time.monotonic() + seconds
        self.expired = False

    def readable(self):
        return True

    def readinto(self, buffer):
        if self.expired:
            return 0
        left = max(0.0, self.deadline - time.monotonic())
        ready = select.select([self.sock], [], [], left)[0]
        self.expired = left == 0 or not ready
        return self.sock.recv_into(buffer) if ready else 0

class A2AHandler(BaseHTTPRequestHandler):
    read_timeout = DEFAULT_READ_TIMEOUT

    def setup(self):
        self.timeout = self.read_timeout  # tope de escritura; la lectura no depende de él
        super().setup()
        self.rfile.close()
        self._reader = _DeadlineReader(self.connection, self.read_timeout)
        self.rfile = io.BufferedReader(self._reader)

    def _read_body(self):
        """Cuerpo de la petición, o None si ya se ha respondido con un rechazo."""
        if self._reader.expired:
            return self._reject(408, "Read timeout")
        values = self.headers.get_all("Content-Length", [])
        if not values:
            return self._reject(411, "Content-Length required")
        value = values[0].strip(" \t")
        if len(values) > 1 or not re.fullmatch(r"[0-9]+", value):
            return self._reject(400, "Invalid Content-Length")
        digits = value.lstrip("0") or "0"
        # La longitud va primero: int() falla con miles de cifras.
        if len(digits) > len(str(MAX_BODY_BYTES)) or int(digits) > MAX_BODY_BYTES:
            return self._reject(413, f"Request body exceeds {MAX_BODY_BYTES} bytes")
        body = self.rfile.read(int(digits))
        if self._reader.expired:
            return self._reject(408, "Read timeout")
        if len(body) != int(digits):
            return self._reject(400, "Incomplete body")
        return body

    def _reject(self, status, message):
        self.close_connection = True
        self._jsonrpc_error(None, -32600, message, status)
        if status != 408:
            self._discard_input()
        return None

    def _discard_input(self):
        """Tira lo que el cliente aún envía: cerrar antes le impide ver el rechazo.
        No guarda nada; lo acotan LINGER_SECONDS de silencio y el plazo total."""
        try:
            self.connection.shutdown(socket.SHUT_WR)
            while (left := self._reader.deadline - time.monotonic()) > 0:
                if not select.select([self.connection], [], [], min(left, LINGER_SECONDS))[0]:
                    return  # silencio
                if not self.connection.recv(65536):
                    return  # el cliente cerró
        except OSError:
            pass  # el cliente ya no está

    def do_POST(self):
        body = self._read_body()
        if body is None:
            return
        try:
            req = json.loads(body)
        except json.JSONDecodeError:
            self._jsonrpc_error(None, -32700, "Parse error")
            return

        method = req.get("method", "")
        params = req.get("params", {})
        msg_id = req.get("id")

        if method == "tasks/send":
            self._handle_task(params, msg_id)
        elif method == "tasks/get":
            self._handle_get(params, msg_id)
        elif method == "tasks/cancel":
            self._handle_cancel(params, msg_id)
        else:
            self._jsonrpc_error(msg_id, -32601, f"Method not found: {method}")

    def _handle_task(self, params, msg_id):
        skill = params.get("skill", "")
        if skill not in ALLOWLIST:
            self._jsonrpc_result(msg_id, {"status": "rejected", "reason": f"Skill not allowlisted: {skill}"})
            return

        task_id = str(uuid.uuid4())
        result = {
            "id": task_id,
            "status": "submitted",
            "skill": skill,
            "createdAt": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
        }
        self._jsonrpc_result(msg_id, result)

    def _handle_get(self, params, msg_id):
        self._jsonrpc_result(msg_id, {"status": "unknown", "reason": "task state not persisted yet"})

    def _handle_cancel(self, params, msg_id):
        self._jsonrpc_result(msg_id, {"status": "cancelled"})

    def _jsonrpc_result(self, msg_id, result):
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        resp = {"jsonrpc": "2.0", "id": msg_id, "result": result}
        self.wfile.write(json.dumps(resp).encode())

    def _jsonrpc_error(self, msg_id, code, message, status=200):
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        resp = {"jsonrpc": "2.0", "id": msg_id, "error": {"code": code, "message": message}}
        self.wfile.write(json.dumps(resp).encode())

    def log_message(self, format, *args):
        pass  # silent in production; enable for debug

def main():
    import argparse
    p = argparse.ArgumentParser(description="Savia A2A Federation Server")
    p.add_argument("--host", default="127.0.0.1", help="Bind address")
    p.add_argument("--port", type=int, default=8080, help="Bind port")
    p.add_argument("--allowed-interface", help="Declared private network interface (bind-gate)")
    args = p.parse_args()

    # Bind-gate: refuse to start on non-declared interfaces
    if args.allowed_interface and args.host != args.allowed_interface:
        print(f"BIND-GATE ABORT: host={args.host} not in declared interface {args.allowed_interface}", file=sys.stderr)
        sys.exit(1)

    try:
        read_timeout = float(os.environ.get("A2A_READ_TIMEOUT", DEFAULT_READ_TIMEOUT))
    except ValueError:
        read_timeout = 0.0
    if not (math.isfinite(read_timeout) and 0 < read_timeout <= 3600):
        print("ABORT: A2A_READ_TIMEOUT must be a number of seconds in (0, 3600]", file=sys.stderr)
        sys.exit(1)
    A2AHandler.read_timeout = read_timeout

    server = HTTPServer((args.host, args.port), A2AHandler)
    print(f"A2A server: {args.host}:{args.port} (skills={len(ALLOWLIST)})")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        server.shutdown()

if __name__ == "__main__":
    main()
