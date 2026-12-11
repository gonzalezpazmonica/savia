"""Sustitución de un antecesor de ROOT por un directorio REAL dentro de _relative, es decir
entre realpath() y el registro de identidad (la ventana que dejaba abierta el primer arreglo).

Uso: python3 -I safe_rmtree_sustitucion_relative.py RUTA_safe_rmtree.py DIR_TRABAJO
Envuelve `_relative` para que `parent` se aparte y lo sustituya `sustituto` justo después
de que safe_remove haya resuelto la raíz. Imprime `rechazado: …`, `error: …` o nada."""
import importlib.util
import os
import sys

spec = importlib.util.spec_from_file_location("safe_rmtree", sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
W = sys.argv[2]
root = os.path.join(W, "parent", "root")
original = m._relative


def envuelta(*args):
    resultado = original(*args)
    os.rename(os.path.join(W, "parent"), os.path.join(W, "parent.orig"))
    os.rename(os.path.join(W, "sustituto"), os.path.join(W, "parent"))
    return resultado


m._relative = envuelta
try:
    m.safe_remove(root, os.path.join(root, "victim"))
except m.Rejected as e:
    print("rechazado:", e)
except OSError as e:
    print("error:", e)
