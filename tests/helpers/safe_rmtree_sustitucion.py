"""Sustitución de un antecesor de ROOT por un directorio REAL entre resolver y abrir.

Uso: python3 -I safe_rmtree_sustitucion.py RUTA_safe_rmtree.py DIR_TRABAJO
Gancho de prueba `_after_resolve` (sin dormir): tras resolver la raíz, `parent` se aparta
y en su lugar queda otro directorio real con la misma estructura (`sustituto`). Imprime
`rechazado: …`, `error: …` o nada (si borró)."""
import importlib.util
import os
import sys

spec = importlib.util.spec_from_file_location("safe_rmtree", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
W = sys.argv[2]
root = os.path.join(W, "parent", "root")


def sustituir(*_):
    os.rename(os.path.join(W, "parent"), os.path.join(W, "parent.orig"))
    os.rename(os.path.join(W, "sustituto"), os.path.join(W, "parent"))


try:
    m.safe_remove(root, os.path.join(root, "victim"), _after_resolve=sustituir)
except m.Rejected as e:
    print("rechazado:", e)
except OSError as e:
    print("error:", e)
