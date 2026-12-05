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
        # Reloj fijo en `time.time` (mediodía local, sin el borde de medianoche): sin la variable de pruebas el guard
        # lee `time.time()`, no una constante, y el resultado no depende de la hora a la que corra la suite (r1 P2-3).
        fixed = dg.time.mktime(dg.time.strptime("2026-12-03T12:00:00", "%Y-%m-%dT%H:%M:%S"))
        with mock.patch.object(dg.time, "time", return_value=fixed):
            self._real_clock_grant_is_listed()

    def _real_clock_grant_is_listed(self):
        fmt = "%Y-%m-%dT%H:%M:%S"
        ts = dg.time.time()
        now = dg.time.localtime(ts)
        emitida = dg.time.strftime(fmt, dg.time.localtime(ts - 3600))
        # Igual que scripts/dome-grant.sh: la caducidad es el menor de 23:59:59 y emitida + el máximo.
        fin_de_dia = dg.time.strftime("%Y-%m-%dT23:59:59", now)
        tope = dg.time.strftime(fmt, dg.time.localtime(ts - 3600 + dg.GRANT_MAX_SECONDS))
        end = min(fin_de_dia, tope)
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

    def test_grant_lookup_failure_keeps_the_ask(self):
        """Si leer concesiones lanza, no se concede nada: el aviso (`ask`) se mantiene, no pasa (falla cerrado)."""
        reg = Path(self.tmp, "projects/savia-vaults")
        reg.mkdir(parents=True)
        vault = Path(self.tmp, "vaults/g")
        vault.mkdir(parents=True)
        (reg / "savia-vaults.domes.json").write_text(
            json.dumps({"version": 1, "domes": {"g": {"path": str(vault), "confidentiality": "N2"}}}),
            encoding="utf-8")
        payload = json.dumps({"tool_name": "read", "tool_input": {"filePath": str(vault / "a.md")},
                              "session_id": "s1", "cwd": self.tmp})
        self.put("g.json", GOOD)
        env = {**os.environ, **self.env, "SAVIA_DOME_READ_DIR": os.path.join(self.tmp, "marks")}
        with mock.patch.dict(os.environ, env, clear=False):
            os.environ.pop("SAVIA_SPACE_DOMES_FILE", None)
            self.assertEqual(dg.decide_payload(payload, self.tmp)[0], "pass")
            with mock.patch.object(dg, "active_grants", side_effect=RuntimeError("boom")):
                self.assertEqual(dg.decide_payload(payload, self.tmp)[0], "ask")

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


# r3f P2: horas locales que no existen (salto DST) o son ambiguas; mismas entradas contra Python y TS.
DST_TZ = "Europe/Madrid"
DST_CASES = {
    "2026-03-29T02:30:00": "none",   # no existe: 02:00 pasa a 03:00
    "2026-03-29T02:00:00": "none",
    "2026-03-29T02:59:59": "none",
    "2026-03-29T03:00:00": "real",
    "2026-03-29T01:59:59": "real",
    "2026-10-25T02:30:00": "real",   # ambigua (ocurre dos veces): existe, se acepta
    "2026-12-03T10:00:00": "real",
}
_CLOCK_ENV = {"SAVIA_DOME_GRANTS_DIR": "/x", "SAVIA_DOME_GRANT_NOW": ""}


def _ts_runtime():
    for cand in (shutil.which("bun"), os.path.expanduser("~/.bun/bin/bun")):
        if cand and os.access(cand, os.X_OK):
            return [cand]
    node = shutil.which("node")
    if node:
        probe = __import__("subprocess").run([node, "--experimental-strip-types", "--no-warnings", "-e", ""],
                                              capture_output=True)
        if probe.returncode == 0:
            return [node, "--experimental-strip-types", "--no-warnings"]
    return None


class GrantTimeDst(unittest.TestCase):
    def _py(self, text: str):
        import subprocess
        import sys
        code = ("import importlib.util,sys;"
                f"s=importlib.util.spec_from_file_location('d',{str(ROOT / '.claude/hooks/lib/dome_guard.py')!r});"
                "m=importlib.util.module_from_spec(s);s.loader.exec_module(m);"
                "r=m.grant_now({m.GRANTS_DIR_ENV:'/x',m.GRANT_NOW_ENV:sys.argv[1]});"
                "print('none' if r is None else repr(r))")
        out = subprocess.run([__import__("sys").executable, "-I", "-c", code, text], capture_output=True, text=True,
                             env={"PATH": os.environ.get("PATH", ""), "TZ": DST_TZ}, check=True)
        return out.stdout.strip()

    def _ts(self, text: str):
        import subprocess
        rt = _ts_runtime()
        if rt is None:
            if os.environ.get("SAVIA_REQUIRE_TS") == "1":
                self.fail("SAVIA_REQUIRE_TS=1 y no hay runtime TypeScript")
            self.skipTest("sin runtime TypeScript")
        lib = ROOT / "scripts/opencode-plugin/savia-gates/lib/dome-guard.ts"
        code = (f"import {{ grantNow }} from {str(lib)!r};"
                f"const r = grantNow({{ SAVIA_DOME_GRANTS_DIR: '/x', SAVIA_DOME_GRANT_NOW: {text!r} }});"
                "console.log(r === null ? 'none' : String(r));")
        with tempfile.TemporaryDirectory() as d:
            script = Path(d, "probe.ts")
            script.write_text(code, encoding="utf-8")
            out = subprocess.run(rt + [str(script)], capture_output=True, text=True, check=True,
                                 env={"PATH": os.environ.get("PATH", ""), "HOME": os.environ.get("HOME", ""),
                                      "TZ": DST_TZ})
        return out.stdout.strip()

    def test_python_rejects_nonexistent_local_time(self):
        for text, kind in DST_CASES.items():
            got = self._py(text)
            self.assertEqual(got == "none", kind == "none", f"{text}: {got}")

    def test_python_and_ts_agree_on_dst_inputs(self):
        for text, kind in DST_CASES.items():
            py, ts = self._py(text), self._ts(text)
            self.assertEqual(py == "none", ts == "none", f"{text}: py={py} ts={ts}")
            self.assertEqual(ts == "none", kind == "none", f"{text}: ts={ts}")
            if py != "none":
                self.assertAlmostEqual(float(py), float(ts), places=3, msg=text)


if __name__ == "__main__":
    unittest.main()
