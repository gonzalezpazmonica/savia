"""El paso de datos de workflow-hmac-check opera sobre un solo repositorio.

Hallazgo de Codex (tests cruzados): `git -C A fetch` + `git -C B rev-parse` con A != B
obtenía la exención, aunque rev-parse comprobase un repositorio distinto del descargado.
Caso negativo: misma ruta o ninguna ruta siguen aceptándose.
"""
import importlib.util
from pathlib import Path
import unittest

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "workflow-hmac-check.py"
SPEC = importlib.util.spec_from_file_location("workflow_hmac_check_misma_ruta", SCRIPT)
CHECKER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(CHECKER)

ENV = {"H": "${{ github.event.pull_request.head.sha }}"}


def step(fetch_c="", check_c=""):
    run = (f'git{fetch_c} fetch origin "+refs/pull/42/head:refs/remotes/pr-head" && '
           f'test "$(git{check_c} rev-parse refs/remotes/pr-head)" = "$H"')
    return {"name": "datos", "env": dict(ENV), "run": run}


class MismaRutaTests(unittest.TestCase):
    def test_rutas_distintas_se_rechazan(self):
        self.assertFalse(CHECKER._data_only_step(step(" -C repo-a", " -C repo-b")))

    def test_ruta_solo_en_fetch_se_rechaza(self):
        self.assertFalse(CHECKER._data_only_step(step(" -C repo-a", "")))

    def test_ruta_solo_en_rev_parse_se_rechaza(self):
        self.assertFalse(CHECKER._data_only_step(step("", " -C repo-a")))

    def test_rutas_equivalentes_pero_no_identicas_se_rechazan(self):
        # La ruta ha de ser idéntica letra a letra: no se aceptan equivalentes que exijan resolverlas.
        self.assertFalse(CHECKER._data_only_step(step(" -C repo", " -C repo/sub/..")))

    def test_la_exencion_no_se_aplica_con_rutas_distintas(self):
        doc = {"jobs": {"a": {"steps": [step(" -C repo-a", " -C repo-b")]}}}
        self.assertTrue(CHECKER.checks_out_pr_head(doc))

    def test_caso_negativo_misma_ruta_se_acepta(self):
        self.assertTrue(CHECKER._data_only_step(step(" -C repo", " -C repo")))

    def test_caso_negativo_sin_ruta_se_acepta(self):
        self.assertTrue(CHECKER._data_only_step(step("", "")))

    def test_caso_negativo_misma_ruta_con_barras_se_acepta(self):
        self.assertTrue(CHECKER._data_only_step(step(" -C dir/repo", " -C dir/repo")))


if __name__ == "__main__":
    unittest.main()
