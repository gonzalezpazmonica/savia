"""CodeQL py/redos en merge_path_guard.TEXT_RULES: la detección de `gh pr [-opts] merge`
en texto plano debe ser lineal y conservar todos los bloqueos."""
import importlib.util
import pathlib
import time
import unittest

_PATH = pathlib.Path(__file__).resolve().parents[2] / "scripts/lib/merge_path_guard.py"
_spec = importlib.util.spec_from_file_location("merge_path_guard", _PATH)
mpg = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(mpg)


def _blocks(text: str) -> bool:
    an = mpg.Analyzer()
    an.text = text
    try:
        an.text_check(text, "test")
    except mpg.Blocked:
        return True
    return False


PATHOLOGICAL = [
    "gh pr " + "-! " * 16_700,
    "gh pr " + "-! -! " * 8_300 + "x",
    "gh pr " + "-a b " * 12_500 + "x",
    "gh pr -! " * 5_500,
]

BLOQUEA = [
    "gh pr merge 1",
    "gh pr -R o/r merge 1",
    "gh pr --repo o/r merge 1",
    "gh pr -R o/r --admin merge 1",
    "gh pr -x merge",
    "echo hi; gh pr -R o/r -x y merge;",
    "gh   pr   merge   1",
    "(gh pr merge 1)",
    "gh pr " + "-! " * 5_000 + "merge 1",
    "gh pr " + "-a b " * 5_000 + "merge 1",
    "gh pr review 1 --approve",
    "pulls/1/merge",
]

NO_BLOQUEA = [
    "gh pr list",
    "gh pr view 1",
    "gh pr -R o/r view 1",
    "gh pr mergeable 1",
    "gh pr merge-queue 1",
    "gh pr -R merge-x view",
    "git merge origin/main",
    "agh pr merge 1",
    "gh-pr merge 1",
    "gh pr -x",
    "gh pr " + "-! " * 5_000,
]


class MergePathGuardText(unittest.TestCase):
    def test_entrada_patologica_resuelve_rapido(self):
        for payload in PATHOLOGICAL:
            with self.subTest(payload=payload[:20]):
                self.assertGreaterEqual(len(payload), 49_000)
                t0 = time.process_time()  # CPU propia: la carga ajena no cuenta
                _blocks(payload)
                self.assertLess(time.process_time() - t0, 0.1)

    def test_muchas_almohadillas_en_un_heredoc_se_preparan_en_tiempo_lineal(self):
        # Una sola línea: buscar su final y su sustitución en cada # era cuadrático.
        payload = "cat <<EOF\n" + "# " * 50_000 + "$(x)\nEOF"
        t0 = time.process_time()
        mpg.prepare(payload)
        self.assertLess(time.process_time() - t0, 0.5)

    def test_muchas_barras_en_una_orden_no_tokenizable_en_tiempo_lineal(self):
        # La vía de reserva recorría la racha de barras desde cada barra: era cuadrática.
        payload = "echo '" + "\\" * 16_000
        t0 = time.process_time()
        mpg.Analyzer().check(payload)
        self.assertLess(time.process_time() - t0, 0.5)

    def test_casos_de_bloqueo_se_mantienen(self):
        for text in BLOQUEA:
            with self.subTest(text=text[:40]):
                self.assertTrue(_blocks(text))

    def test_casos_negativos_no_bloquean(self):
        for text in NO_BLOQUEA:
            with self.subTest(text=text[:40]):
                self.assertFalse(_blocks(text))


if __name__ == "__main__":
    unittest.main()
