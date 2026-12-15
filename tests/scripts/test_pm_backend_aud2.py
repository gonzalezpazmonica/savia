"""Auditoría externa 2026-12-11: pm-backend-query.py.

P1: el `path` de iteración devuelto por Azure se inserta en un literal WIQL sin escapar.
P2: una respuesta HTTP de error con JSON válido se convertía en lista vacía.
Sin red: subprocess.run está sustituido. Ejecutable con pytest o con unittest.
"""
import importlib.util
import json
import subprocess
import unittest
from pathlib import Path
from unittest import mock

SCRIPT = Path(__file__).parent.parent.parent / "scripts" / "pm-backend-query.py"
spec = importlib.util.spec_from_file_location("pmq", SCRIPT)
pmq = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pmq)

BACKEND = {"org_url": "https://dev.azure.example/o", "project": "Demo"}


class _R:
    def __init__(self, out, rc=0, err=""):
        self.stdout, self.returncode, self.stderr = out, rc, err


def _fake(calls, iter_path="Demo\\S1", wiql_out=None):
    def run(cmd, **kw):
        calls.append(cmd)
        if any("iterations" in c for c in cmd):
            return _R(json.dumps({"value": [{"name": "S1", "path": iter_path}]}))
        return _R(wiql_out if wiql_out is not None else '{"workItems":[]}\n200')
    return run


class PmBackendAud2(unittest.TestCase):
    def test_path_con_comilla_se_escapa_en_el_wiql(self):
        calls = []
        with mock.patch.object(subprocess, "run", _fake(calls, iter_path="X' OR [System.WorkItemType] = 'Bug' --")):
            pmq._ado_sprint_status(BACKEND, "pat")
        body = json.loads(calls[-1][calls[-1].index("-d") + 1])["query"]
        self.assertIn("'X'' OR [System.WorkItemType] = ''Bug'' --'", body)

    def test_http_error_con_json_valido_no_es_lista_vacia(self):
        with mock.patch.object(subprocess, "run", lambda cmd, **kw: _R('{"message":"unauthorized"}\n401')):
            with self.assertRaises(RuntimeError):
                pmq._ado_wiql("SELECT 1", "https://x/o", "Demo", "pat")

    def test_json_sin_workitems_no_es_lista_vacia(self):
        with mock.patch.object(subprocess, "run", lambda cmd, **kw: _R('{"message":"x"}\n200')):
            with self.assertRaises(RuntimeError):
                pmq._ado_wiql("SELECT 1", "https://x/o", "Demo", "pat")

    def test_respuesta_correcta_devuelve_items(self):
        with mock.patch.object(subprocess, "run", lambda cmd, **kw: _R('{"workItems":[{"id":3}]}\n200')):
            self.assertEqual(pmq._ado_wiql("SELECT 1", "https://x/o", "Demo", "pat"), [{"id": 3}])

    def test_error_http_en_sprint_status_se_propaga_como_error(self):
        calls = []
        with mock.patch.object(subprocess, "run", _fake(calls, wiql_out='{"message":"no"}\n403')):
            out = pmq._ado_sprint_status(BACKEND, "pat")
        self.assertIn("error", out)
        self.assertEqual(out["items"], [])
    def test_http_403_con_workitems_validos_no_devuelve_items(self):
        # Discrimina la comprobación de HTTP: el JSON es válido y trae workItems,
        # solo el código de estado delata el error.
        calls = []
        with mock.patch.object(subprocess, "run", _fake(calls, wiql_out='{"workItems":[{"id":1}]}\n403')):
            out = pmq._ado_sprint_status(BACKEND, "pat")
        self.assertIn("error", out)
        self.assertEqual(out["items"], [])

    def test_cli_sale_distinto_de_cero_si_hay_error(self):
        backend = {"type": "azure-devops", "org_url": "https://x/o", "project": "Demo"}
        err = {"error": "HTTP 403", "items": []}
        with mock.patch.object(pmq, "_detect_backend", lambda: backend), \
             mock.patch.object(pmq, "_resolve_pat", lambda: "pat"), \
             mock.patch.object(pmq, "_ado_sprint_status", lambda b, p: err), \
             mock.patch("sys.argv", ["pmq", "--sprint-status", "--json"]), \
             mock.patch("sys.stdout"):
            self.assertEqual(pmq.main(), 1)

    def test_cli_sale_cero_en_mock(self):
        with mock.patch.object(pmq, "_detect_backend", lambda: {"type": "none"}), \
             mock.patch("sys.argv", ["pmq", "--sprint-status", "--json"]), \
             mock.patch("sys.stdout"):
            self.assertEqual(pmq.main(), 0)


if __name__ == "__main__":
    unittest.main()
