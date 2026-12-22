"""Revisión r1 (P2-4): una longitud negativa nunca da la petición por completa.

El caso con sockets reales está en test_zeroclaw_wifi_server_poll.py.

Ejecutar: python3 -m unittest tests/python/test_wifi_server.py
"""
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "zeroclaw" / "firmware"))


def _req(length, body=b""):
    return b"POST /cmd HTTP/1.0\r\nContent-Length: %s\r\n\r\n%s" % (length, body)


class CompleteTest(unittest.TestCase):
    def setUp(self):
        sys.modules.pop("lib.wifi_server", None)
        sys.modules.pop("lib", None)
        from lib.wifi_server import MiniHTTPServer
        self.srv = MiniHTTPServer(None)

    def test_longitud_negativa_nunca_esta_completa(self):
        for length, body in ((b"-1", b""), (b"-5", b"in"), (b"-5", b"info")):
            self.assertFalse(self.srv._complete(_req(length, body)), (length, body))

    def test_longitud_cero_y_exacta_siguen_completas(self):
        self.assertTrue(self.srv._complete(_req(b"0")))
        self.assertTrue(self.srv._complete(_req(b"4", b"info")))
        self.assertFalse(self.srv._complete(_req(b"4", b"in")))


if __name__ == "__main__":
    unittest.main()
