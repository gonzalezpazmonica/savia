"""Reproducción del informe de Codex (2026-12-09): carrera sobre un antecesor de ROOT.

Uso: python3 -I safe_rmtree_carrera.py RUTA_safe_rmtree.py DIR_TRABAJO
Tras la PRIMERA resolución de la raíz, `parent` pasa a ser un enlace a `evil`; se llama a
safe_remove(parent/root, parent/root/victim) e imprime `rechazado: …` / `error: …` o nada."""
import importlib.util
import os
import sys

spec = importlib.util.spec_from_file_location("safe_rmtree", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
W = sys.argv[2]
root = os.path.join(W, "parent", "root")
real = os.path.realpath
estado = {"hecho": False}


def realpath(p, *a, **k):
    r = real(p, *a, **k)
    if not estado["hecho"] and os.path.abspath(p) == root:
        estado["hecho"] = True
        os.rename(os.path.join(W, "parent"), os.path.join(W, "parent.orig"))
        os.symlink(os.path.join(W, "evil"), os.path.join(W, "parent"))
    return r


m.os.path.realpath = realpath
try:
    m.safe_remove(root, os.path.join(root, "victim"))
except m.Rejected as e:
    print("rechazado:", e)
except OSError as e:
    print("error:", e)
