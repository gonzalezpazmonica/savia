#!/usr/bin/env python3
"""Revisión r1 (aud14): clases POSIX y escapes dentro de una clase en gitignore-whitelist-delta.py.

Se quita una exclusión fina que ocultaba un fichero bajo una excepción (!) con clase de caracteres:
la candidata generada debe casar con la ruta real y el hook debe bloquear (1) o no poder evaluar (2).
Variable SCRIPT: ruta alternativa al script (para probar un parche en una copia).
"""
import json
import os
import subprocess
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SCRIPT = os.environ.get("SCRIPT") or os.path.join(ROOT, ".claude", "hooks", "lib", "gitignore-whitelist-delta.py")
BASE = "pro" + "jects"


def run(tool_input, gitignore):
    with tempfile.TemporaryDirectory() as d:
        with open(os.path.join(d, ".gitignore"), "w") as fh:
            fh.write(gitignore)
        env = dict(os.environ, CLAUDE_PROJECT_DIR=d)
        p = subprocess.run([sys.executable, SCRIPT], input=json.dumps({"tool_input": tool_input}),
                           text=True, capture_output=True, env=env)
        return p.returncode


def quitar_fina(nombre):
    fina = f"{BASE}/{nombre}dato.txt\n"
    cur = f"{BASE}/*\n!{BASE}/{nombre}\n{fina}"
    return run({"file_path": ".gitignore", "old_string": fina, "new_string": ""}, cur)


class Clases(unittest.TestCase):
    def test_clase_posix_en_medio(self):
        self.assertEqual(quitar_fina("a[[:alpha:]]b/"), 1)

    def test_clase_posix_inicial(self):
        self.assertEqual(quitar_fina("[[:upper:]]x/"), 1)

    def test_corchete_escapado_en_clase(self):
        self.assertEqual(quitar_fina("a[\\]]b/"), 1)

    def test_escape_en_medio_de_clase(self):
        self.assertEqual(quitar_fina("a[b\\]c]/"), 1)

    def test_guion_escapado_en_clase(self):
        self.assertEqual(quitar_fina("a[\\-]b/"), 1)

    def test_clase_negada_con_posix(self):
        self.assertEqual(quitar_fina("a[![:digit:]]b/"), 1)

    def test_rango(self):
        self.assertEqual(quitar_fina("a[b-d]c/"), 1)

    def test_clase_de_equivalencia_no_se_resuelve_falla_cerrado(self):
        # Si la candidata no casa con su propio patrón según git, nunca devolver 0.
        self.assertIn(quitar_fina("a[[=a=]]b/"), (1, 2))

    def test_candidata_que_no_casa_devuelve_2(self):
        # Clase POSIX desconocida: git no la admite como carácter; la candidata no casa: fallar cerrado.
        self.assertIn(quitar_fina("a[[:nada:]]b/"), (1, 2))

    def test_irrelevante_no_bloquea(self):
        cur = f"{BASE}/*\n*.log\n"
        self.assertEqual(run({"file_path": ".gitignore", "old_string": "*.log\n", "new_string": ""}, cur), 0)


class Blancos(unittest.TestCase):
    def test_git_solo_quita_espacios_finales_no_tabuladores(self):
        import importlib.util
        spec = importlib.util.spec_from_file_location("gwd", SCRIPT)
        mod = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(mod)
        self.assertEqual(mod.sin_blancos_finales("a\t"), "a\t")
        self.assertEqual(mod.sin_blancos_finales("a  "), "a")
        self.assertEqual(mod.sin_blancos_finales("a\\ "), "a\\ ")


if __name__ == "__main__":
    unittest.main()
