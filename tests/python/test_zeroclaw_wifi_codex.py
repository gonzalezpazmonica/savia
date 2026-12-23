"""Regresión independiente de límites y secretos de ZeroClaw WiFi."""
import importlib.util
import json
import pathlib
import sys
import tempfile
import types
import unittest
from unittest import mock


ROOT = pathlib.Path(__file__).resolve().parents[2]
FIRMWARE_LIB = ROOT / "zeroclaw" / "firmware"
sys.path.insert(0, str(FIRMWARE_LIB))

HOST_MODULE = ROOT / "zeroclaw" / "host" / "esp32_wifi.py"
spec = importlib.util.spec_from_file_location("zeroclaw_esp32_wifi_codex", HOST_MODULE)
wifi_host = importlib.util.module_from_spec(spec)
spec.loader.exec_module(wifi_host)


TOKEN = "invented-token-123456"


class Handler:
    def __init__(self):
        self.calls = []

    def process(self, command):
        self.calls.append(command)
        return {"ok": True}


class Peer:
    def __init__(self, chunks):
        self.chunks = list(chunks)
        self.closed = False
        self.sent = b""

    def setblocking(self, value):
        pass

    def recv(self, size):
        if self.chunks:
            return self.chunks.pop(0)[:size]
        raise BlockingIOError()

    def settimeout(self, value):
        pass

    def sendall(self, data):
        self.sent += data

    def close(self):
        self.closed = True


class Listener:
    def __init__(self, peers):
        self.peers = list(peers)

    def accept(self):
        if self.peers:
            return self.peers.pop(0), ("127.0.0.1", 1)
        raise BlockingIOError()


class MicroBytes(bytes):
    """bytes cuyo decode falla como en MicroPython: ignora 'errors' y lanza UnicodeError."""

    def __add__(self, other):
        return MicroBytes(bytes(self) + bytes(other))

    def __radd__(self, other):
        return MicroBytes(bytes(other) + bytes(self))

    def __getitem__(self, key):
        item = bytes(self)[key]
        return MicroBytes(item) if isinstance(key, slice) else item

    def decode(self, encoding="utf-8", errors="strict"):
        try:
            return bytes(self).decode(encoding)
        except UnicodeDecodeError:
            raise UnicodeError()


def command(body):
    return (b"POST /cmd HTTP/1.0\r\nX-Zeroclaw-Token: " + TOKEN.encode()
            + b"\r\nContent-Length: %d\r\n\r\n" % len(body) + body)


class WifiCodexTests(unittest.TestCase):
    def setUp(self):
        # Otras suites sacan el módulo de sys.modules: se importa en cada test
        # para que la clase usada y el reloj parcheado sean del mismo módulo.
        self.module = importlib.import_module("lib.wifi_server")

    def make_server(self, peers=()):
        handler = Handler()
        server = self.module.MiniHTTPServer(handler, token=TOKEN)
        server.sock = Listener(peers)
        return server, handler

    def poll_until_closed(self, server, peer, ticks):
        clock = types.SimpleNamespace(
            ticks_ms=mock.Mock(side_effect=ticks),
            ticks_diff=lambda now, since: now - since,
        )
        with mock.patch.object(self.module, "time", clock):
            for _ in ticks:
                server.poll()
                if peer.closed:
                    break

    def test_fragmented_slow_request_expires_without_dispatch(self):
        peer = Peer([b"POST /cmd HTTP/1.0\r\nX-Zeroclaw-Token: " + TOKEN.encode() + b"\r\nContent-Length: 8\r\n\r\n", b"ab"])
        server, handler = self.make_server([peer])
        self.poll_until_closed(server, peer, [0, 400, 800, 1000])
        self.assertTrue(peer.closed)
        self.assertEqual(handler.calls, [])

    def test_invalid_or_oversized_content_length_never_dispatches(self):
        for header in (b"-1", b"oops", b"3\r\nContent-Length: 0", b"2049"):
            with self.subTest(content_length=header):
                peer = Peer([b"POST /cmd HTTP/1.0\r\nX-Zeroclaw-Token: " + TOKEN.encode() + b"\r\nContent-Length: " + header + b"\r\n\r\nrun"])
                server, handler = self.make_server([peer])
                server.MAX_REQUEST = 128
                self.poll_until_closed(server, peer, [0, 1000])
                self.assertEqual(handler.calls, [])

    def test_pending_limit_drops_oldest_and_later_valid_request_runs(self):
        limit = self.module.MiniHTTPServer.MAX_PENDING
        hanging = [Peer([]) for _ in range(limit)]
        good = Peer([b"POST /cmd HTTP/1.0\r\nX-Zeroclaw-Token: " + TOKEN.encode() + b"\r\nContent-Length: 4\r\n\r\ninfo"])
        server, handler = self.make_server(hanging + [good])
        with mock.patch.object(self.module, "time", types.SimpleNamespace(ticks_ms=lambda: 0, ticks_diff=lambda now, since: now - since)):
            for _ in range(limit + 1):
                server.poll()
        self.assertTrue(hanging[0].closed)
        self.assertEqual(handler.calls, ["info"])

    def run_body(self, headers, body):
        head = b"POST /cmd HTTP/1.0\r\nX-Zeroclaw-Token: " + TOKEN.encode() + b"\r\n"
        peer = Peer([head + headers + b"\r\n" + body])
        server, handler = self.make_server([peer])
        self.poll_until_closed(server, peer, [0, 1000])
        self.assertTrue(peer.closed)
        return handler.calls

    def test_post_without_recognised_content_length_never_dispatches(self):
        for headers in (b"", b"Content-Length : 10\r\n", b"Transfer-Encoding: chunked\r\n"):
            with self.subTest(headers=headers):
                self.assertEqual(self.run_body(headers, b"4\r\nled "), [])

    def test_undecodable_byte_in_request_line_does_not_skip_length_check(self):
        peer = Peer([b"PO\xffST /cmd HTTP/1.0\r\nX-Zeroclaw-Token: " + TOKEN.encode() + b"\r\n\r\nled "])
        server, handler = self.make_server([peer])
        self.poll_until_closed(server, peer, [0, 1000])
        self.assertEqual(handler.calls, [])

    def poll_like_main(self, server, now):
        """Una vuelta de main.py, que se traga lo que salga de poll()."""
        clock = types.SimpleNamespace(ticks_ms=lambda: now, ticks_diff=lambda a, b: a - b)
        with mock.patch.object(self.module, "time", clock):
            try:
                server.poll()
            except Exception:
                pass

    def test_non_utf8_request_without_token_is_closed_and_next_one_served(self):
        bad = Peer([MicroBytes(b"GET /\xff HTTP/1.0\r\n\r\n")])
        good = Peer([command(b"info")])
        server, handler = self.make_server([bad, good])
        self.poll_like_main(server, 0)
        self.poll_like_main(server, 0)
        self.assertEqual(handler.calls, ["info"])
        self.poll_like_main(server, server.DEADLINE_MS)
        self.assertTrue(bad.closed)
        self.assertEqual(bad.sent, b"")
        self.assertEqual(server.pending, [])

    def test_no_held_command_runs_later_in_a_burst(self):
        bad = Peer([MicroBytes(b"GET /\xff HTTP/1.0\r\n\r\n")])
        names = ["c%d" % i for i in range(self.module.MiniHTTPServer.MAX_PENDING)]
        server, handler = self.make_server([bad] + [Peer([command(n.encode())]) for n in names])
        self.poll_like_main(server, 0)
        for index in range(len(names)):
            self.poll_like_main(server, 0)
            self.assertEqual(handler.calls, names[:index + 1])

    def test_any_error_while_processing_drops_only_that_connection(self):
        class Broken(Peer):
            def recv(self, size):
                raise MemoryError()

        bad = Broken([])
        good = Peer([command(b"info")])
        server, handler = self.make_server([bad, good])
        self.poll_like_main(server, 0)
        self.assertTrue(bad.closed)
        self.poll_like_main(server, 0)
        self.assertEqual(handler.calls, ["info"])
        self.assertEqual(server.pending, [])

    def test_error_sizing_a_request_never_dispatches_it(self):
        peer = Peer([command(b"info")])
        server, handler = self.make_server([peer])
        with mock.patch.object(server, "_request_size", side_effect=RuntimeError()):
            self.poll_like_main(server, 0)
        self.assertTrue(peer.closed)
        self.assertEqual(handler.calls, [])
        self.assertEqual(server.pending, [])

    def test_request_size_treats_unicode_error_as_invalid(self):
        server, _ = self.make_server()
        self.assertIsNone(server._request_size(MicroBytes(b"GET /\xff HTTP/1.0\r\n\r\n")))

    def test_body_is_cut_to_declared_content_length(self):
        self.assertEqual(self.run_body(b"Content-Length: 2\r\n", b"info"), ["in"])

    def test_wrong_token_never_dispatches_command(self):
        handler = Handler()
        server = self.module.MiniHTTPServer(handler, token=TOKEN)
        request ="POST /cmd HTTP/1.0\r\nX-Zeroclaw-Token: wrong-invented-token\r\n\r\nrun"
        server._handle(request)
        self.assertEqual(handler.calls, [])

    def test_deploy_config_sends_secrets_from_temporary_file_only(self):
        config = {"wifi_pass": "invented-wifi-secret", "http_token": TOKEN}
        versioned = ROOT / "zeroclaw" / "firmware" / "config.json"
        before = versioned.read_bytes()
        seen = {}

        def fake_run(cmd, **kwargs):
            path = pathlib.Path(cmd[-2])
            seen["path"] = path
            seen["payload"] = json.loads(path.read_text())
            return mock.Mock(returncode=0, stdout="", stderr="")

        with mock.patch.object(wifi_host.subprocess, "run", side_effect=fake_run):
            ok, _ = wifi_host.deploy_config(config)
        self.assertTrue(ok)
        self.assertEqual(seen["payload"], config)
        self.assertFalse(seen["path"].exists())
        self.assertEqual(versioned.read_bytes(), before)
        self.assertNotIn(config["wifi_pass"].encode(), before)
        self.assertNotIn(config["http_token"].encode(), before)


if __name__ == "__main__":
    unittest.main()
