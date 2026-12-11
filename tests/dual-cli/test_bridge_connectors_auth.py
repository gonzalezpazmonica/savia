"""GET /connectors exige la misma autenticación que el resto de rutas no públicas.

Hallazgo P2 de la auditoría externa sobre bc04e00: la ruta devolvía
connectors.json sin credenciales. Servidor real en bucle local; HOME apunta a
un directorio temporal con un connectors.json que contiene un valor marcador.
"""
import sys
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))

from test_bridge_se528_auth import TOKEN, BridgeServerCase  # noqa: E402

MARKER = "marcador-no-debe-filtrarse"


class ConnectorsAuthTests(BridgeServerCase):
    def setUp(self):
        super().setUp()
        home = Path(tempfile.mkdtemp())
        self.addCleanup(lambda: __import__("shutil").rmtree(home, ignore_errors=True))
        cfg = home / "savia" / ".claude"
        cfg.mkdir(parents=True)
        (cfg / "connectors.json").write_text(json.dumps({"svc": {"key": MARKER}}))
        p = patch.object(Path, "home", classmethod(lambda cls: home))
        p.start()
        self.addCleanup(p.stop)

    def test_without_credentials_is_401_and_no_content(self):
        status, _, body = self.req("GET", "/connectors")
        self.assertEqual(status, 401)
        self.assertNotIn(MARKER.encode(), body)

    def test_invalid_bearer_is_401_and_no_content(self):
        status, _, body = self.req("GET", "/connectors", self.bearer("x" * 43))
        self.assertEqual(status, 401)
        self.assertNotIn(MARKER.encode(), body)

    def test_valid_bearer_is_200_with_connectors(self):
        status, _, body = self.req("GET", "/connectors", self.bearer(TOKEN))
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(body)["status"], "configured")

    def test_unconfigured_without_credentials_is_401(self):
        (Path.home() / "savia" / ".claude" / "connectors.json").unlink()
        self.assertEqual(self.req("GET", "/connectors")[0], 401)


if __name__ == "__main__":
    unittest.main()
