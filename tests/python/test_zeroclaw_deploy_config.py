"""Auditoría 14 zeroclaw-firmware (P2): deploy_config() no toca el árbol.

Escribía wifi_pass y http_token en el firmware/config.json versionado antes de
llamar a mpremote, y allí se quedaban aunque el despliegue fallara.

Ejecutar: python3 -m unittest tests/python/test_zeroclaw_deploy_config.py
"""
import json
import subprocess
import sys
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "zeroclaw"))

from host import esp32_wifi  # noqa: E402

TRACKED = ROOT / "zeroclaw" / "firmware" / "config.json"
CONFIG = {"wifi_ssid": "TestSSID", "wifi_pass": "pass-de-prueba",
          "http_token": "token-de-prueba-0123"}


class DeployConfigTest(unittest.TestCase):
    def setUp(self):
        original = TRACKED.read_bytes()
        self.addCleanup(TRACKED.write_bytes, original)
        self.original = original
        self.sent = None

    def _run(self, outcome):
        def fake(cmd, **kwargs):
            src = Path(cmd[cmd.index("cp") + 1])
            self.assertEqual(cmd[-1], ":config.json")
            self.sent = (src, json.loads(src.read_text()))
            if isinstance(outcome, Exception):
                raise outcome
            return subprocess.CompletedProcess(cmd, outcome, "", "")

        with mock.patch.object(esp32_wifi.subprocess, "run", fake):
            return esp32_wifi.deploy_config(CONFIG)

    def test_no_escribe_secretos_en_el_arbol(self):
        for outcome, ok in ((0, True), (1, False),
                            (FileNotFoundError("mpremote"), False),
                            (subprocess.TimeoutExpired("mpremote", 15), False)):
            with self.subTest(outcome=outcome):
                self.assertIs(self._run(outcome)[0], ok)
                src, payload = self.sent
                self.assertEqual(payload, CONFIG)
                self.assertNotIn(ROOT, src.resolve().parents)
                self.assertFalse(src.exists(), "el temporal con secretos queda")
                self.assertEqual(TRACKED.read_bytes(), self.original)


if __name__ == "__main__":
    unittest.main()
