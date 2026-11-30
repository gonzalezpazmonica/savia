"""Las suites del guard de cúpulas no dejan basura en el directorio temporal.

El 2026-11-29 /tmp (tmpfs) tenía 12 072 directorios dome-guard-* y se quedó sin inodos. Una ejecución
completa ya limpiaba; la basura la dejaban las ejecuciones cortadas por una señal (`timeout`, un trabajador
que se cierra): Python dejaba su workspace en curso y bun los ~500 de la tabla compartida, que solo borraba
en `afterEach`. Cada caso mide con un TMPDIR propio, completo y cortado con SIGTERM a mitad.
"""
from __future__ import annotations

import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PY_SUITE = ROOT / "tests/python/test_dome_guard.py"
TS_DIR = ROOT / "scripts/opencode-plugin/savia-gates"
TS_SUITE = "__tests__/dome-guard.test.ts"
BUN = shutil.which("bun")


def require_bun(case: unittest.TestCase) -> None:
    """Sin bun salta; con SAVIA_REQUIRE_TS=1 falla, igual que los pasos de paridad de CI."""
    if BUN:
        return
    if os.environ.get("SAVIA_REQUIRE_TS") == "1":
        case.fail("bun no está instalado y SAVIA_REQUIRE_TS=1 exige ejecutar la suite TS")
    case.skipTest("bun no está instalado: la suite TS no se puede ejecutar aquí")


def leftovers(tmp: str) -> list[str]:
    return sorted(n for n in os.listdir(tmp) if n.startswith(("dome-guard", "dome-read")))


def busy(tmp: str) -> bool:
    """Hay algún workspace de caso vivo (directamente o dentro de la raíz de la ejecución)."""
    for n in os.listdir(tmp):
        p = os.path.join(tmp, n)
        if n.startswith("dome-guard") and os.path.isdir(p):
            if n.startswith(("dome-guard-run-", "dome-guard-ts-run-")):
                try:
                    if any(c.startswith("dome-guard") for c in os.listdir(p)):
                        return True
                except OSError:
                    pass
            else:
                return True
    return False


def chmod_back(tmp: str) -> None:
    for dirpath, dirnames, _ in os.walk(tmp):
        for d in dirnames:
            p = os.path.join(dirpath, d)
            if not os.path.islink(p):
                os.chmod(p, 0o755)


class Base(unittest.TestCase):
    def tmpdir(self) -> str:
        parent = os.environ.get("DOME_GUARD_LEAK_PARENT") or os.path.join(os.path.expanduser("~"), ".cache")
        os.makedirs(parent, exist_ok=True)
        tmp = tempfile.mkdtemp(prefix="leak-probe-", dir=parent)

        def purge():
            chmod_back(tmp)
            shutil.rmtree(tmp, ignore_errors=True)
        self.addCleanup(purge)
        return tmp

    def env(self, tmp: str) -> dict:
        return {**os.environ, "TMPDIR": tmp, "TMP": tmp, "TEMP": tmp}

    def killed_midway(self, argv: list[str], cwd: Path) -> list[str]:
        tmp = self.tmpdir()
        proc = subprocess.Popen(argv, cwd=cwd, env=self.env(tmp), stdout=subprocess.DEVNULL,
                                stderr=subprocess.DEVNULL, start_new_session=True)
        try:
            deadline = time.monotonic() + 60
            while not busy(tmp) and proc.poll() is None and time.monotonic() < deadline:
                time.sleep(0.05)
            self.assertIsNone(proc.poll(), "la suite terminó antes de poder cortarla")
            time.sleep(1.5)  # en mitad de la tabla compartida
            proc.send_signal(signal.SIGTERM)
            # Cortar es parar: la suite no puede tragarse la señal y seguir con los casos que faltan
            # (unittest captura SystemExit en cada test y continúa; revisión r1, P1-1).
            try:
                proc.wait(timeout=2)
            except subprocess.TimeoutExpired:
                self.fail("la suite siguió viva más de 2 s tras SIGTERM")
            self.assertIn(proc.returncode, (128 + signal.SIGTERM, -signal.SIGTERM),
                          "la suite no salió con el código de SIGTERM")
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
        return leftovers(tmp)


class PythonSuite(Base):
    ARGV = [sys.executable, "-m", "unittest", str(PY_SUITE)]

    def test_full_run_leaves_nothing(self):
        tmp = self.tmpdir()
        r = subprocess.run(self.ARGV, cwd=ROOT, env=self.env(tmp), capture_output=True, text=True, timeout=600)
        self.assertEqual(r.returncode, 0, r.stderr[-2000:])
        self.assertEqual(leftovers(tmp), [])

    def test_run_cut_by_sigterm_leaves_nothing(self):
        self.assertEqual(self.killed_midway(self.ARGV, ROOT), [])


class TypeScriptSuite(Base):
    def setUp(self):
        require_bun(self)

    def test_full_run_leaves_nothing(self):
        tmp = self.tmpdir()
        r = subprocess.run([BUN, "test", TS_SUITE], cwd=TS_DIR, env=self.env(tmp), capture_output=True, text=True,
                           timeout=600)
        self.assertEqual(r.returncode, 0, r.stderr[-2000:])
        self.assertEqual(leftovers(tmp), [])

    def test_run_cut_by_sigterm_leaves_nothing(self):
        self.assertEqual(self.killed_midway([BUN, "test", TS_SUITE], TS_DIR), [])


if __name__ == "__main__":
    unittest.main()
