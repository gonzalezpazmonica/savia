"""Las cabeceras del guard de cúpulas y la spec deben decir lo mismo que el código (r1 P2-B, P2-C).

Si el código exime `python -m unittest|pytest` o excluye `-O`/`--open-files-in-pager`, la documentación lo nombra.
"""
from __future__ import annotations

import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PY = ROOT / ".claude/hooks/lib/dome_guard.py"
TS = ROOT / "scripts/opencode-plugin/savia-gates/lib/dome-guard.ts"
SPEC = ROOT / "docs/specs/SE-436-savia-space-projects-and-domes.spec.md"


def header(path: Path, n: int = 45) -> str:
    return "\n".join(path.read_text(encoding="utf-8").splitlines()[:n])


class DocsMatchCode(unittest.TestCase):
    def test_cabecera_python_nombra_unittest(self):
        self.assertIn("unittest", header(PY))

    def test_cabecera_ts_nombra_unittest(self):
        self.assertIn("unittest", header(TS))

    def test_spec_nombra_exclusion_de_open_files_in_pager(self):
        text = SPEC.read_text(encoding="utf-8")
        self.assertIn("--open-files-in-pager", text)
        self.assertIn("`-O`", text)


if __name__ == "__main__":
    unittest.main()
