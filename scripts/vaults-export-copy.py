#!/usr/bin/env python3
"""vaults-export-copy.py — copia un .md de una cúpula sin seguir enlaces (sin TOCTOU).

Uso: vaults-export-copy.py --check-root <raiz>  (0 ok · 5 raíz/ancestro enlazado)
     vaults-export-copy.py <raiz_cupula> <ruta_relativa> <destino> <rango_max>
Abre cada componente con O_NOFOLLOW desde un descriptor de la raíz, comprueba que el
resultado es un fichero regular (fstat sobre el mismo descriptor), lee UNA vez los bytes,
decide el nivel sobre esos bytes y escribe esos mismos bytes. Salidas:
  0 exportado · 3 filtrado por nivel (nivel en stdout) · 4 enlace/no regular/ilegible
  · 5 raíz o ancestro enlazado/ilegible (el wrapper debe abortar, no filtrar).
"""
import os
import stat
import sys

import yaml

RANKS = {"N1": 1, "N2": 2, "N3": 3, "N4": 4, "N4b": 5}


MAX_FRONTMATTER = 64 * 1024


class RootError(OSError):
    pass


def open_root(root):
    """Abre la raíz recorriendo la ruta absoluta desde "/" con O_NOFOLLOW; RootError si falla."""
    flags_dir = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    # Ni la raíz ni NINGUNO de sus ancestros pueden ser enlaces.
    if not os.path.isabs(root):
        raise RootError("raíz no absoluta")
    root_parts = [p for p in root.split("/") if p]
    if not root_parts or any(p in (".", "..") for p in root_parts):
        raise RootError("raíz no válida")
    fd = os.open("/", os.O_RDONLY | os.O_DIRECTORY)
    try:
        for part in root_parts:
            nxt = os.open(part, flags_dir, dir_fd=fd)
            os.close(fd)
            fd = nxt
    except OSError as exc:
        os.close(fd)
        raise RootError(str(exc)) from exc
    except BaseException:
        os.close(fd)
        raise
    return fd


def read_nofollow(root, rel):
    flags_dir = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    parts = [p for p in rel.split("/") if p]
    if not parts or any(p in (".", "..") for p in parts):
        raise OSError("ruta no válida")
    fd = open_root(root)
    try:
        for part in parts[:-1]:
            nxt = os.open(part, flags_dir, dir_fd=fd)
            os.close(fd)
            fd = nxt
        ffd = os.open(parts[-1], os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=fd)
    finally:
        os.close(fd)
    try:
        if not stat.S_ISREG(os.fstat(ffd).st_mode):
            raise OSError("no regular")
        with os.fdopen(ffd, "rb", closefd=False) as fh:
            return fh.read()
    finally:
        os.close(ffd)


def frontmatter_level(data):
    """Nivel declarado en el frontmatter, o "" si no consta o no se puede interpretar.

    Se lee como YAML: clave duplicada (en cualquier mapa), YAML roto, bloque sin cerrar o
    valor no textual dan nivel desconocido, como la cuarentena del motor (note-level.ts).
    """
    lines = data.decode("utf-8", "replace").split("\n")
    if lines[0] != "---" or "---" not in lines[1:]:
        return ""
    block = "\n".join(lines[1:lines.index("---", 1)])
    if len(block) > MAX_FRONTMATTER:
        return ""
    try:
        root = yaml.compose(block, Loader=yaml.SafeLoader)
        if not isinstance(root, yaml.MappingNode) or _has_duplicate_keys(root, set()):
            return ""
    except (yaml.YAMLError, RecursionError):
        return ""
    values = [v for k, v in root.value if _key_name(k) == "confidentiality"]
    if len(values) != 1 or values[0].tag != "tag:yaml.org,2002:str":
        return ""
    return " ".join(values[0].value.split())


def _key_name(key):
    """Nombre de una clave escalar; `confidentiality` sin distinguir mayúsculas ni espacios."""
    if not isinstance(key, yaml.ScalarNode):
        return None
    name = key.value
    return "confidentiality" if name.strip().lower() == "confidentiality" else name


def _has_duplicate_keys(node, seen):
    """True si algún mapa del frontmatter repite una clave."""
    if id(node) in seen:  # alias ya recorrido
        return False
    seen.add(id(node))
    if isinstance(node, yaml.SequenceNode):
        return any(_has_duplicate_keys(item, seen) for item in node.value)
    if not isinstance(node, yaml.MappingNode):
        return False
    keys = set()
    for key, value in node.value:
        name = _key_name(key)
        if name is not None:
            if name in keys:
                return True
            keys.add(name)
        if _has_duplicate_keys(key, seen) or _has_duplicate_keys(value, seen):
            return True
    return False


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "--check-root":
        try:
            os.close(open_root(sys.argv[2]))
        except OSError:
            return 5
        return 0
    root, rel, dest, max_rank = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4])
    try:
        data = read_nofollow(root, rel)
    except RootError:
        return 5
    except OSError:
        return 4
    level = frontmatter_level(data)
    if RANKS.get(level, 99) > max_rank:
        print(level)
        return 3
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    with open(dest, "wb") as out:
        out.write(data)
    return 0


if __name__ == "__main__":
    sys.exit(main())
