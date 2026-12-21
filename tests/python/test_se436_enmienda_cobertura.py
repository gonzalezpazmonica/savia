"""La enmienda de cobertura de SE-436 debe declarar el alcance del arreglo previo de vault_domes (r1).

El arreglo `emptyDomesError` cubre solo vault_domes y vive en una rama sin fusionar; la enmienda
debe decirlo con fichero y no suponer que vault_search, vault_rag, vault_query o Space ya están cubiertos.
"""
from __future__ import annotations

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SPEC = ROOT / "docs/specs/SE-436-savia-space-projects-and-domes.spec.md"


def enmienda() -> str:
    text = SPEC.read_text(encoding="utf-8")
    m = re.search(r"## Enmienda 2026-12-17: estados de cobertura.*?(?=\n## )", text, re.S)
    assert m, "falta la enmienda de cobertura"
    return m.group(0)


class EnmiendaCitaArregloPrevio(unittest.TestCase):
    def test_cita_el_arreglo_de_vault_domes_con_fichero(self):
        self.assertIn("projects/savia-vaults/src/server/domes-empty.ts", enmienda())

    def test_declara_que_solo_cubre_vault_domes(self):
        e = enmienda()
        self.assertRegex(e, r"solo (cubre )?`?vault_domes`?")
        for otro in ("vault_search", "vault_rag", "vault_query", "cliente de Space"):
            self.assertIn(otro, e)

    def test_declara_que_no_esta_en_main(self):
        self.assertIn("sin fusionar", enmienda())


class EnmiendaPasaElCicloDocumental(unittest.TestCase):
    def test_document_cycle_check_no_avisa_de_la_enmienda(self):
        import subprocess

        out = subprocess.run(
            ["bash", str(ROOT / "scripts/document-cycle-check.sh")],
            capture_output=True, text=True, cwd=ROOT, check=False,
        ).stdout
        self.assertNotIn("estados de cobertura", out)


if __name__ == "__main__":
    unittest.main()
