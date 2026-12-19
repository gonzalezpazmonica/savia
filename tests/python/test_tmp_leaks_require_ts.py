"""Sin bun, los tests de basura en TMPDIR de las suites TS saltan; con SAVIA_REQUIRE_TS=1 fallan.

Igual que los pasos de paridad de CI: si el runtime TS es obligatorio, faltar no puede pasar en verde
(revisión r1 de la rama tests-sin-basura-tmp, P2-2). Cada caso ejecuta la clase TS con un PATH sin bun.
"""
from __future__ import annotations

import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
TARGETS = ["test_dome_guard_tmp_leaks.TypeScriptSuite", "test_suites_no_tmp_leaks.TypeScriptSuites"]


def run_without_bun(target: str, require: bool) -> subprocess.CompletedProcess:
    with tempfile.TemporaryDirectory(prefix="no-bun-path-") as empty:
        env = {k: v for k, v in os.environ.items() if k != "SAVIA_REQUIRE_TS"}
        env["PATH"] = empty
        if require:
            env["SAVIA_REQUIRE_TS"] = "1"
        return subprocess.run([sys.executable, "-m", "unittest", "-v", target], cwd=HERE, env=env,
                              capture_output=True, text=True, timeout=120)


class RequireTs(unittest.TestCase):
    def test_without_bun_skips_by_default(self):
        for target in TARGETS:
            with self.subTest(target=target):
                r = run_without_bun(target, require=False)
                self.assertEqual(r.returncode, 0, r.stderr[-2000:])
                self.assertIn("skipped", r.stderr)

    def test_without_bun_fails_when_ts_is_required(self):
        for target in TARGETS:
            with self.subTest(target=target):
                r = run_without_bun(target, require=True)
                self.assertNotEqual(r.returncode, 0, r.stderr[-2000:])
                self.assertIn("SAVIA_REQUIRE_TS", r.stderr)


if __name__ == "__main__":
    unittest.main()
