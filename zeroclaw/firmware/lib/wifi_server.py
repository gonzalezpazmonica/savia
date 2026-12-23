# ZeroClaw WiFi HTTP server — wireless Savia↔ESP32 comms instead of serial USB.
import json
import socket
import gc
import time


class MiniHTTPServer:
    """Tiny HTTP server for ESP32 — handles JSON commands over WiFi.

    GET /ping → {"pong": true, "ip": "..."}; with token: POST /cmd, GET /status.

    SE-442 #25: binds only to the STA interface address (not every
    interface) and refuses to start without a shared token of
    MIN_TOKEN_LEN+ chars; /cmd and /status need header X-Zeroclaw-Token.
    """
    MIN_TOKEN_LEN = 16
    MAX_PENDING = 4      # incomplete connections kept; the oldest is dropped
    DEADLINE_MS = 1000   # total time to send the whole request
    MAX_REQUEST = 2048

    def __init__(self, handler, port=80, token=None):
        self.handler = handler
        self.port = port
        self.token = token or ""
        self.sock = None
        self.pending = []  # [socket, bytes received, accept ticks]

    def start(self):
        """Start listening on the STA IP."""
        if len(self.token) < self.MIN_TOKEN_LEN:
            raise ValueError("http_token missing or shorter than %d chars" % self.MIN_TOKEN_LEN)
        import network
        ip = network.WLAN(network.STA_IF).ifconfig()[0]
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self.sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.sock.bind((ip, self.port))
        self.sock.listen(2)
        self.sock.setblocking(False)
        print(f"HTTP server on {ip}:{self.port}")
        return ip

    def _authorized(self, lines):
        """Constant-time compare of X-Zeroclaw-Token (no hmac in MicroPython)."""
        got = ""
        for ln in lines[1:]:
            if not ln:
                break
            if ':' in ln and ln.split(':', 1)[0].strip().lower() == 'x-zeroclaw-token':
                got = ln.split(':', 1)[1].strip()
        want = self.token
        if not want or len(got) != len(want):
            return False
        diff = 0
        for a, b in zip(got, want):
            diff |= ord(a) ^ ord(b)
        return diff == 0

    def poll(self):
        """Accept and read without blocking; answer complete requests only."""
        if not self.sock:
            return
        try:
            cl = self.sock.accept()[0]
            cl.setblocking(False)
            if len(self.pending) >= self.MAX_PENDING:
                self.pending.pop(0)[0].close()
            self.pending.append([cl, b"", time.ticks_ms()])
        except OSError:
            pass  # No connection waiting
        for conn in list(self.pending):
            try:
                self._serve(conn)
            except Exception:
                # one bad request must never stall the others: drop it, unrun
                if conn in self.pending:
                    self.pending.remove(conn)
                try:
                    conn[0].close()
                except Exception:
                    pass

    def _serve(self, conn):
        """Read what one connection has; run and close it when it is over."""
        cl, data, since = conn
        eof = False
        try:
            chunk = cl.recv(self.MAX_REQUEST + 1 - len(data))
            eof = not chunk
            data = conn[1] = data + chunk
        except OSError:
            pass  # Nothing to read yet; the deadline bounds real errors
        size = self._request_size(data)
        done = size is not None
        expired = time.ticks_diff(time.ticks_ms(), since) >= self.DEADLINE_MS
        if done or eof or expired or len(data) > self.MAX_REQUEST:
            self.pending.remove(conn)
            if done and len(data) <= self.MAX_REQUEST:
                self._reply(cl, data[:size])
            cl.close()
            gc.collect()

    def _complete(self, data):
        """Headers ended and Content-Length bytes of body received."""
        return self._request_size(data) is not None

    def _request_size(self, data):
        """Bytes that make up the request, or None while it must not run."""
        end = data.find(b"\r\n\r\n")
        if end < 0:
            return None
        length = None
        for ln in data[:end].lower().split(b"\r\n")[1:]:
            if ln.startswith(b"content-length:"):
                if length is not None:
                    return None  # repeated: ambiguous framing, never dispatched
                try:
                    length = int(ln[15:])
                except ValueError:
                    return None
        if length is None:
            # same decoding as _handle, so both read the same request line.
            # MicroPython ignores 'ignore' and raises on a non-UTF-8 byte.
            try:
                line = data[:end].decode('utf-8', 'ignore').split('\r\n')[0]
            except UnicodeError:
                return None
            if line.split(' ')[:2] == ["POST", "/cmd"]:
                return None  # a command needs a declared length
            return len(data)
        # negative never completes
        if not 0 <= length <= len(data) - end - 4:
            return None
        return end + 4 + length

    def _reply(self, cl, data):
        try:
            cl.settimeout(0.5)  # a peer that does not read cannot stall us
            body = self._handle(data.decode('utf-8', 'ignore')).encode()
            cl.sendall(("HTTP/1.0 200 OK\r\nContent-Type: application/json\r\n"
                        "Access-Control-Allow-Origin: *\r\n"
                        "Content-Length: %d\r\n\r\n" % len(body)).encode() + body)
        except Exception as e:
            try:
                err = json.dumps({"error": str(e)})
                cl.sendall(("HTTP/1.0 500 Error\r\n\r\n" + err).encode())
            except Exception:
                pass

    def _handle(self, request):
        """Route request to handler."""
        lines = request.split('\r\n')
        method, path = "GET", "/"
        parts = lines[0].split(' ')
        if len(parts) >= 2:
            method, path = parts[0], parts[1]
        if path == "/ping":
            import network
            ip = network.WLAN(network.STA_IF).ifconfig()[0]
            return json.dumps({"pong": True, "ip": ip})

        if path in ("/status", "/cmd") and not self._authorized(lines):
            return json.dumps({"error": "unauthorized"})

        if path == "/status":
            return json.dumps(self.handler.process("info"))
        if path == "/cmd" and method == "POST":
            body = ""
            if '\r\n\r\n' in request:
                body = request.split('\r\n\r\n', 1)[1]
            if body:
                return json.dumps(self.handler.process(body))
            return json.dumps({"error": "no body"})

        return json.dumps({"error": f"unknown: {method} {path}",
                           "routes": ["/ping", "/status", "/cmd"]})

    def stop(self):
        while self.pending:
            self.pending.pop()[0].close()
        if self.sock:
            self.sock.close()
            self.sock = None
