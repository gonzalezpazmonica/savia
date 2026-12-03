"""Concesión diaria de cúpula (SE-436 S5b, enmienda 2026-12-03): comprobaciones que la tabla compartida no puede
expresar (propietario distinto, ids no simples, reloj ilegible, tipo de cúpula).

Los casos de decisión (read, grep, bash, caducada, enlace, permisos...) están en la tabla compartida
tests/hooks/fixtures/dome-guard-cases.json, que ejecutan test_dome_guard.py, dome-guard.test.ts y la prueba de paridad.
"""
from __future__ import annotations

import importlib.util
import json
import os
import shutil
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("dome_guard", ROOT / ".claude/hooks/lib/dome_guard.py")
dg = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(dg)

NOW = "2026-12-03T10:00:00"
GOOD = {"cupula": "g", "nivel": "N2", "emitida": "2026-12-03T08:00:00", "caduca": "2026-12-03T18:00:00",
        "emisor": "operadora"}
DOME = {"id": "g", "root": "/x/g", "level": 2}


class ActiveGrants(unittest.TestCase):
    def setUp(self):
        self.tmp = os.path.realpath(tempfile.mkdtemp(prefix="dome-grant-"))
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)
        self.dir = os.path.join(self.tmp, "grants")
        os.mkdir(self.dir, 0o700)
        self.env = {dg.GRANTS_DIR_ENV: self.dir, dg.GRANT_NOW_ENV: NOW}

    def put(self, name: str, body, mode: int = 0o600) -> str:
        path = os.path.join(self.dir, name)
        Path(path).write_text(body if isinstance(body, str) else json.dumps(body), encoding="utf-8")
        os.chmod(path, mode)
        return path

    def test_valid_grant_is_listed(self):
        self.put("g.json", GOOD)
        self.assertEqual(dg.active_grants([DOME], self.env), ["g"])

    def test_default_directory_is_under_home(self):
        self.assertEqual(dg.grants_dir({}), os.path.join(os.path.expanduser("~"), ".savia", "dome-grants"))

    def test_only_n2_domes_get_a_grant(self):
        self.put("g.json", GOOD)
        for level in (1, 3, 4):
            self.assertEqual(dg.active_grants([dict(DOME, level=level)], self.env), [], level)

    def test_other_owner_file_is_ignored(self):
        self.put("g.json", GOOD)
        with mock.patch.object(dg.os, "geteuid", return_value=os.geteuid() + 1):
            self.assertEqual(dg.active_grants([DOME], self.env), [])

    def test_other_owner_directory_is_ignored(self):
        self.put("g.json", GOOD)
        real = os.lstat
        me = os.geteuid()

        def lstat(path, *a, **k):
            st = real(path, *a, **k)
            if os.fspath(path) == self.dir:
                return os.stat_result((st.st_mode, st.st_ino, st.st_dev, st.st_nlink, me + 1, st.st_gid, st.st_size,
                                       int(st.st_atime), int(st.st_mtime), int(st.st_ctime)))
            return st

        with mock.patch.object(dg.os, "lstat", side_effect=lstat):
            self.assertEqual(dg.active_grants([DOME], self.env), [])

    def test_ids_that_are_not_plain_file_names_are_ignored(self):
        for bad in ("../g", ".g", "a/b", "", "g g", "g\n", "..", "."):
            os.makedirs(os.path.join(self.dir, "a"), exist_ok=True)
            self.put("g.json", GOOD)
            self.assertEqual(dg.active_grants([dict(DOME, id=bad)], self.env), [], repr(bad))

    def test_unreadable_clock_fails_closed(self):
        self.put("g.json", GOOD)
        for bad in ("", "ayer", "2026-12-03", "2026-12-03T10:00:00Z", "2026-13-03T10:00:00"):
            self.assertEqual(dg.active_grants([DOME], dict(self.env, **{dg.GRANT_NOW_ENV: bad})), [], bad)

    def test_real_clock_when_no_override(self):
        now = dg.time.localtime()
        # Una concesión emitida hace una hora no existe para un reloj real a menos de una hora de la medianoche
        # anterior; se construye con las marcas reales, y se salta si cruzaría el día.
        if now.tm_hour < 2:
            self.skipTest("a menos de dos horas de la medianoche local")
        fmt = "%Y-%m-%dT%H:%M:%S"
        ts = dg.time.time()
        emitida = dg.time.strftime(fmt, dg.time.localtime(ts - 3600))
        end = dg.time.strftime("%Y-%m-%dT23:59:59", now)
        self.put("g.json", dict(GOOD, emitida=emitida, caduca=end))
        self.assertEqual(dg.active_grants([DOME], {dg.GRANTS_DIR_ENV: self.dir}), ["g"])

    def test_payload_context_is_not_needed_and_grant_reaches_the_verdict(self):
        """De extremo a extremo: sin `dome_context`, nube por defecto, la concesión evita el aviso."""
        reg = Path(self.tmp, "projects/savia-vaults")
        reg.mkdir(parents=True)
        vault = Path(self.tmp, "vaults/g")
        vault.mkdir(parents=True)
        (reg / "savia-vaults.domes.json").write_text(
            json.dumps({"version": 1, "domes": {"g": {"path": str(vault), "confidentiality": "N2"}}}),
            encoding="utf-8")
        payload = json.dumps({"tool_name": "read", "tool_input": {"filePath": str(vault / "a.md")},
                              "session_id": "s1", "cwd": self.tmp})
        env = {**os.environ, **self.env, "SAVIA_DOME_READ_DIR": os.path.join(self.tmp, "marks")}
        with mock.patch.dict(os.environ, env, clear=False):
            os.environ.pop("SAVIA_SPACE_DOMES_FILE", None)
            self.assertEqual(dg.decide_payload(payload, self.tmp)[0], "ask")
            self.put("g.json", GOOD)
            self.assertEqual(dg.decide_payload(payload, self.tmp)[0], "pass")

    def test_clock_override_needs_the_grants_dir_override(self):
        """P2-2 (r1): `SAVIA_DOME_GRANT_NOW` sola no congela el reloj de producción; con el directorio de pruebas sí."""
        import time
        self.assertAlmostEqual(dg.grant_now({dg.GRANT_NOW_ENV: NOW}), time.time(), delta=5)
        self.assertEqual(dg.grant_now(self.env), dg.grant_time(NOW))

    def test_clock_override_ignored_with_empty_grants_dir(self):
        """r1 P2-1: un directorio vacío es «sin redirección» (el real); el reloj no se fija, igual que en TS."""
        import time
        env = {dg.GRANT_NOW_ENV: NOW, dg.GRANTS_DIR_ENV: ""}
        self.assertAlmostEqual(dg.grant_now(env), time.time(), delta=5)

    def test_wildcard_dotdir_under_absolute_home_asks(self):
        """r1 P1-1: el destino manda, no el literal `.savia`; la ruta absoluta del HOME también cuenta."""
        home = os.path.expanduser("~")
        reg = Path(self.tmp, "projects/savia-vaults")
        reg.mkdir(parents=True)
        (reg / "savia-vaults.domes.json").write_text(
            json.dumps({"version": 1, "domes": {"g": {"path": str(Path(self.tmp, "vaults/g")), "confidentiality": "N2"}}}),
            encoding="utf-8")
        for cmd in (f"cd {home}/.sav* && cd dome-gr* && touch g.json", f"cd {home} && cd .s*/dome* && touch g.json"):
            payload = json.dumps({"tool_name": "bash", "tool_input": {"command": cmd}, "cwd": self.tmp})
            with mock.patch.dict(os.environ, {**os.environ, **self.env}, clear=False):
                os.environ.pop("SAVIA_SPACE_DOMES_FILE", None)
                v = dg.decide_payload(payload, self.tmp)
            self.assertEqual(v[0], "ask", cmd)
            self.assertIn("dome-grant.sh", v[1], cmd)


if __name__ == "__main__":
    unittest.main()
