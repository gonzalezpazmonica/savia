#!/usr/bin/env python3
"""exit-package-copy.py — copia un spec sin seguir enlaces (sin TOCTOU check/copia).

Uso: exit-package-copy.py <raiz> <ruta_relativa> <destino>
Abre cada componente de la ruta relativa con O_NOFOLLOW desde un descriptor de la raíz,
comprueba con fstat que es un fichero regular y copia esos mismos bytes.
Salida 0 copiado · 4 enlace/no regular/ilegible.
"""
import os
import stat
import sys


def read_nofollow(root, rel):
    parts = [p for p in rel.split("/") if p]
    if not parts or any(p in (".", "..") for p in parts):
        raise OSError("ruta no válida")
    # Ni la raíz ni ninguno de sus ancestros pueden ser enlaces: se recorre la ruta
    # absoluta desde "/" componente a componente con O_NOFOLLOW.
    if not os.path.isabs(root):
        raise OSError("raíz no absoluta")
    root_parts = [p for p in root.split("/") if p]
    if not root_parts or any(p in (".", "..") for p in root_parts):
        raise OSError("raíz no válida")
    flags_dir = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
    fd = os.open("/", os.O_RDONLY | os.O_DIRECTORY)
    try:
        for part in root_parts:
            nxt = os.open(part, flags_dir, dir_fd=fd)
            os.close(fd)
            fd = nxt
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


def main():
    root, rel, dest = sys.argv[1], sys.argv[2], sys.argv[3]
    try:
        data = read_nofollow(root, rel)
    except OSError:
        return 4
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    with open(dest, "wb") as out:
        out.write(data)
    return 0


if __name__ == "__main__":
    sys.exit(main())
