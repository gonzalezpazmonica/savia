"""Auditoría 14 zeroclaw-firmware (P2 bloqueante): poll() no bloquea el bucle.

Una conexión TCP sin datos dejaba a poll() hasta 2 s en recv(), y con él el
watchdog, el heartbeat y la entrada serie de main.py. Sockets reales en
loopback; el reloj de MicroPython (ticks_ms) se sustituye por uno controlado.

Ejecutar: python3 -m unittest tests/python/test_zeroclaw_wifi_server_poll.py
"""
import socket
import sys
import time
import types
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "zeroclaw" / "firmware"))

LOOP = "127.0.0.1"
TOKEN = "s3cret-token-0123"


class FakeWLAN:
    def __init__(self, _iface):
        pass

    def ifconfig(self):
        return (LOOP, "255.0.0.0", LOOP, LOOP)


class Handler:
    def __init__(self):
        self.calls = []

    def process(self, cmd):
        self.calls.append(cmd)
        return {"ok": True}


def _head(length):
    return ("POST /cmd HTTP/1.0\r\nX-Zeroclaw-Token: %s\r\n"
            "Content-Length: %d\r\n\r\n" % (TOKEN, length)).encode()


class WifiServerPollTest(unittest.TestCase):
    def setUp(self):
        net = types.ModuleType("network")
        net.STA_IF = 0
        net.WLAN = FakeWLAN
        mods = mock.patch.dict(sys.modules, {"network": net})
        mods.start()
        self.addCleanup(mods.stop)
        sys.modules.pop("lib.wifi_server", None)
        sys.modules.pop("lib", None)
        import lib.wifi_server as ws
        self.now = 0
        clock = types.SimpleNamespace(ticks_ms=lambda: self.now,
                                      ticks_diff=lambda a, b: a - b)
        patched = mock.patch.object(ws, "time", clock, create=True)
        patched.start()
        self.addCleanup(patched.stop)
        self.srv = ws.MiniHTTPServer(Handler(), port=0, token=TOKEN)
        self.srv.start()
        self.addCleanup(self.srv.stop)
        self.port = self.srv.sock.getsockname()[1]

    def _connect(self, data=b""):
        c = socket.create_connection((LOOP, self.port), timeout=1)
        self.addCleanup(c.close)
        if data:
            c.sendall(data)
        time.sleep(0.02)
        return c

    def _poll(self, times=1):
        """Sondea y exige que ninguna llamada retenga el bucle principal."""
        for _ in range(times):
            t0 = time.monotonic()
            self.srv.poll()
            self.assertLess(time.monotonic() - t0, 0.5, "poll() bloqueó")
            time.sleep(0.01)

    def _read(self, c):
        """Lee hasta que el servidor cierra; None si la conexión sigue abierta."""
        c.settimeout(0.3)
        out = b""
        try:
            while True:
                chunk = c.recv(1024)
                if not chunk:
                    return out
                out += chunk
        except socket.timeout:
            return None
        except ConnectionResetError:
            return out

    def test_conexion_sin_datos_no_bloquea(self):
        self._connect()
        self._poll(3)

    def test_peticion_completa_se_atiende(self):
        c = self._connect(_head(4) + b"info")
        self._poll(2)
        self.assertIn(b'{"ok": true}', self._read(c))
        self.assertEqual(self.srv.handler.calls, ["info"])

    def test_peticion_partida_se_ejecuta_entera_una_vez(self):
        c = self._connect(_head(10)[:20])
        self._poll()
        c.sendall(_head(10)[20:] + b"led ")
        self._poll(2)
        self.assertEqual(self.srv.handler.calls, [], "ejecutó un cuerpo truncado")
        c.sendall(b"blink ")
        self._poll(3)
        self.assertEqual(self.srv.handler.calls, ["led blink "])
        self.assertIn(b'{"ok": true}', self._read(c))

    def test_plazo_total_cierra_la_incompleta_aunque_gotee(self):
        c = self._connect(b"POST /cmd")
        self._poll()
        for _ in range(4):
            self.now += 300
            try:
                c.sendall(b"x")
            except OSError:
                break
            self._poll()
        self.assertIsNotNone(self._read(c), "la conexión incompleta sigue abierta")
        self.assertEqual(self.srv.handler.calls, [])

    def test_incompletas_limitadas_y_el_cliente_legitimo_entra(self):
        idle = [self._connect() for _ in range(2)]
        self._poll(2)
        for _ in range(8):
            idle.append(self._connect())
            self._poll()
        self.assertLessEqual(len(self.srv.pending), self.srv.MAX_PENDING)
        c = self._connect(_head(4) + b"info")
        self._poll(2)
        self.assertIn(b'{"ok": true}', self._read(c))
        self.assertEqual(self._read(idle[0]), b"", "la más antigua se descarta")

    def test_cuerpo_truncado_con_cierre_no_se_ejecuta(self):
        c = self._connect(_head(10) + b"led ")
        c.shutdown(socket.SHUT_WR)
        self._poll(3)
        self.assertEqual(self.srv.handler.calls, [])
        self.assertEqual(self._read(c), b"")

    def test_content_length_negativo_no_se_ejecuta(self):
        c = self._connect(_head(-5) + b"in")
        self._poll(2)
        try:
            c.sendall(b"fo")
        except OSError:
            pass  # el servidor ya pudo cerrar
        self._poll(2)
        self.assertEqual(self.srv.handler.calls, [], "ejecutó un cuerpo truncado")
        c.shutdown(socket.SHUT_WR)
        self._poll(2)
        self.assertEqual(self.srv.handler.calls, [])

    def test_peticion_demasiado_grande_se_descarta(self):
        c = self._connect(_head(2100) + b"a" * 2100)
        self._poll(3)
        self.assertEqual(self.srv.handler.calls, [])
        self.assertEqual(self._read(c), b"")

    def test_stop_cierra_las_pendientes(self):
        c = self._connect()
        self._poll()
        self.srv.stop()
        self.assertEqual(self._read(c), b"")


if __name__ == "__main__":
    unittest.main()
