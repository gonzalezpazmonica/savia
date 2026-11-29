"""Suites que dejaban directorios en el temporal en cada ejecución completa.

El 2026-11-29 /tmp (tmpfs) se quedó sin inodos por la basura de los tests. Un barrido con TMPDIR propio
por fichero encontró estas suites, que crean temporales con mkdtemp/mktemp -d y nunca los borran. Cada
caso ejecuta una suite entera con un TMPDIR vacío y exige que, al acabar, siga vacío.
Las suites del guard de cúpulas tienen su propio test (test_dome_guard_tmp_leaks.py).
"""
from __future__ import annotations

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BATS = shutil.which("bats")
BUN = shutil.which("bun")
PLUGINS = ROOT / ".opencode/plugins"


def require_bun(case: unittest.TestCase) -> None:
    """Sin bun salta; con SAVIA_REQUIRE_TS=1 falla, igual que los pasos de paridad de CI."""
    if BUN:
        return
    if os.environ.get("SAVIA_REQUIRE_TS") == "1":
        case.fail("bun no está instalado y SAVIA_REQUIRE_TS=1 exige ejecutar la suite TS")
    case.skipTest("bun no está instalado: la suite TS no se puede ejecutar aquí")

BATS_SUITES = [
    "tests/bats/test-se352-memory-origin-gate.bats",
    "tests/bats/test-standards-compliance-gate.bats",
    "tests/bats/f5-close-guard.bats",
]
TS_SUITES = [
    "__tests__/context-origin-stamp.test.ts",
    "__tests__/auto-redact-credentials.test.ts",
    "__tests__/se510-guard-blocks.test.ts",
    "__tests__/guard-blocks.test.ts",
    "__tests__/tdd-gate.test.ts",
    "lib/model-tiers.test.ts",
]


class Base(unittest.TestCase):
    def run_suite(self, argv: list[str], cwd: Path) -> list[str]:
        parent = os.environ.get("DOME_GUARD_LEAK_PARENT") or os.path.join(os.path.expanduser("~"), ".cache")
        os.makedirs(parent, exist_ok=True)
        tmp = tempfile.mkdtemp(prefix="suite-leak-probe-", dir=parent)
        self.addCleanup(shutil.rmtree, tmp, True)
        env = {**os.environ, "TMPDIR": tmp, "TMP": tmp, "TEMP": tmp}
        r = subprocess.run(argv, cwd=cwd, env=env, capture_output=True, text=True, timeout=600)
        self.assertEqual(r.returncode, 0, (r.stdout + r.stderr)[-3000:])
        return sorted(os.listdir(tmp))


@unittest.skipUnless(BATS, "bats no está instalado")
class BatsSuites(Base):
    def test_each_suite_leaves_the_temp_dir_empty(self):
        for suite in BATS_SUITES:
            with self.subTest(suite=suite):
                self.assertEqual(self.run_suite([BATS, suite], ROOT), [])


class TypeScriptSuites(Base):
    def setUp(self):
        require_bun(self)

    def test_each_suite_leaves_the_temp_dir_empty(self):
        for suite in TS_SUITES:
            with self.subTest(suite=suite):
                self.assertEqual(self.run_suite([BUN, "test", f"./{suite}"], PLUGINS), [])


if __name__ == "__main__":
    unittest.main()
