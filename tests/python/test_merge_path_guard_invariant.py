"""SE-488 R3, invariante del guard de fusiones: todo lo que main bloquea, se bloquea.

Corpus fijo (órdenes que ya se escaparon) y corpus aleatorio con semilla y tamaño
fijos, comparados contra la lectura de main congelada en merge_path_guard_main_reading.
"""
import contextlib
import importlib.util
import io
import pathlib
import random
import sys
import time
import types
import unittest
from unittest import mock

_HERE = pathlib.Path(__file__).resolve().parent
_PATH = _HERE.parents[1] / "scripts/lib/merge_path_guard.py"


def _load(name: str, path: pathlib.Path):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


mpg = _load("merge_path_guard_invariant", _PATH)
oracle = _load("merge_path_guard_main_reading", _HERE / "merge_path_guard_main_reading.py")


def guard_blocks(text: str) -> bool:
    """Decisión del punto de entrada real (stdin → código de salida)."""
    stdin = types.SimpleNamespace(buffer=io.BytesIO(text.encode("utf-8")))
    with mock.patch.object(sys, "stdin", stdin), contextlib.redirect_stdout(io.StringIO()):
        try:
            return mpg.main() != 0
        except Exception:  # el hook trata un fallo del analizador como bloqueo
            return True


ESCAPADAS = [
    "cat <<EOF\nrepo#12 isn't ready\nEOF\ngh pr merge 1\n# it's done",
    "cat <<'EOF'\nrepo#12 isn't ready\nEOF\ngh pr merge 1\n# it's done",
    "${X/ #}gh pr merge 1\n$e",
]
LEGITIMA = "cat <<EOF\nrepo#12 isn't ready\nEOF\ngh pr view 1\n# it's done"

FRAGMENTOS = [
    "gh pr merge 1", "gh pr view 1", "gh ", "pr ", "merge ", "gh", "review 1 --approve",
    "gh api -X PUT repos/o/r/pulls/1/merge", "#", "# ", " #", "repo#12", "'", "it's ", '"',
    " ", " ", "\n", "\n", ";", " | ", "&& ", "\\", "\\\n", "\r\n", "cat <<EOF\n", "EOF\n",
    "<<<", "${X/ #}", "${X:-", "}", "$e", "$(", ")", "`", "$'", "[[ ", " ]]", "bash -c ",
    "echo ", "x=",
]
SEMILLA, CASOS = 488, 6000


def aleatorias():
    rng = random.Random(SEMILLA)
    for _ in range(CASOS):
        yield "".join(rng.choice(FRAGMENTOS) for _ in range(rng.randint(2, 12)))


class MergePathGuardInvariant(unittest.TestCase):
    def test_ordenes_que_se_escaparon(self):
        for text in ESCAPADAS:
            with self.subTest(text=text):
                self.assertTrue(oracle.main_blocks(text))
                self.assertTrue(guard_blocks(text))

    def test_negativo_orden_de_consulta_junto_a_repo_con_almohadilla(self):
        self.assertFalse(oracle.main_blocks(LEGITIMA))
        self.assertFalse(guard_blocks(LEGITIMA))

    def test_todo_lo_que_main_bloquea_se_bloquea(self):
        inicio = time.process_time()
        de_main, perdidas = 0, []
        for text in aleatorias():
            if oracle.main_blocks(text):
                de_main += 1
                if not guard_blocks(text):
                    perdidas.append(text)
        self.assertGreater(de_main, CASOS // 10)  # el corpus ejercita bloqueos
        self.assertEqual(perdidas[:5], [], f"{len(perdidas)} órdenes que main bloquea y pasan")
        self.assertLess(time.process_time() - inicio, 60)


if __name__ == "__main__":
    unittest.main()
