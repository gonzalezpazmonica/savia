#!/usr/bin/env python3
"""scripts/lib/safe_rmtree.py — borrado recursivo contenido, por descriptores (L13).

Uso: python3 -I safe_rmtree.py ROOT RUTA

Comprobación y borrado son la misma operación sobre descriptores: ROOT se resuelve una
sola vez y se abre desde `/` componente a componente con O_DIRECTORY|O_NOFOLLOW (un
antecesor sustituido por un enlace tras resolverla falla cerrado), y cada componente relativo con os.open(nombre, dir_fd=padre,
O_DIRECTORY|O_NOFOLLOW). Un enlace simbólico en cualquier punto del camino hace fallar
la apertura (ELOOP/ENOTDIR), así que sustituir un antecesor por un enlace entre la
validación y el borrado no puede sacar el borrado de ROOT. Antes de resolver se registra
(st_dev, st_ino) de ROOT con os.stat y, tras abrirla, se compara con os.fstat del
descriptor: un antecesor sustituido por un directorio real aborta. Límite: una sustitución
hecha antes de la llamada (o antes de ese stat) es indistinguible de una ruta legítima. Se borra con
shutil.rmtree(nombre, dir_fd=fd_padre) (exige rmtree.avoids_symlink_attacks) o, si es un
fichero, os.unlink(nombre, dir_fd=fd_padre).

rc 0: borrado, o ruta contenida que no existe (no-op). rc 1: rechazado, sin borrar.
Rechaza: `..`, componentes vacíos, la raíz misma, enlaces en el camino (incluido el último), rutas fuera de ROOT.
"""
import os
import shutil
import sys

DIRFLAGS = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | getattr(os, "O_CLOEXEC", 0)


class Rejected(Exception):
    pass


def _relative(root, path, root_real):
    root_abs = os.path.abspath(root)
    path_abs = path if os.path.isabs(path) else os.path.join(os.getcwd(), path)
    # Sin normalizar: `..` y componentes vacíos se rechazan, no se resuelven.
    parts = path_abs.split("/")
    if ".." in parts:
        raise Rejected("..")
    path_abs = "/" + "/".join(p for p in parts if p not in ("", "."))
    for base in (root_abs, root_real):
        if path_abs.startswith(base.rstrip("/") + "/"):
            rel = path_abs[len(base.rstrip("/")) + 1:]
            comps = rel.split("/")
            if all(comps):
                return comps
    raise Rejected("fuera de ROOT o es la raíz")


def _open_root(root_real):
    """Abre la raíz ya resuelta componente a componente desde `/` con O_NOFOLLOW sobre
    descriptores. Si un antecesor se sustituye por un enlace después de resolver la raíz,
    la apertura falla (ELOOP/ENOTDIR) en vez de seguirlo fuera de la raíz validada."""
    fd = os.open("/", DIRFLAGS)
    try:
        for name in [c for c in root_real.split("/") if c]:
            nfd = os.open(name, DIRFLAGS, dir_fd=fd)
            os.close(fd)
            fd = nfd
        return fd
    except BaseException:
        os.close(fd)
        raise


def safe_remove(root, path, _before_open=None, _after_resolve=None):
    """Borra `path` si queda estrictamente dentro de `root`. `_before_open(nivel, nombre)`
    es un gancho de prueba que se llama justo antes de abrir cada componente;
    `_after_resolve()` se llama entre resolver la raíz y abrirla."""
    if not (shutil.rmtree.avoids_symlink_attacks and os.unlink in os.supports_dir_fd
            and os.rmdir in os.supports_dir_fd and os.open in os.supports_dir_fd):
        raise Rejected("la plataforma no garantiza rmtree por descriptores")
    if not root or not path or "\0" in root or "\0" in path:
        raise Rejected("argumento vacío")
    # Identidad de la raíz ANTES de resolverla (stat sigue enlaces, mismo destino que
    # realpath): el descriptor abierto debe ser ese mismo directorio.
    try:
        st_root = os.stat(root)
    except OSError as e:
        raise Rejected(f"ROOT no se puede leer: {e}")
    # La raíz se resuelve UNA sola vez; se abre sin volver a resolverla.
    root_real = os.path.realpath(root)
    if root_real == "/":
        raise Rejected("ROOT es /")
    comps = _relative(root, path, root_real)
    if _after_resolve:
        _after_resolve()
    try:
        fd = _open_root(root_real)
    except OSError as e:
        raise Rejected(f"ROOT no abre: {e}")
    try:
        st_fd = os.fstat(fd)
        if (st_fd.st_dev, st_fd.st_ino) != (st_root.st_dev, st_root.st_ino):
            raise Rejected("la raíz abierta no es la resuelta (un antecesor cambió entre resolver y abrir)")
        for i, name in enumerate(comps):
            last = i == len(comps) - 1
            if _before_open:
                _before_open(i, name)
            if last:
                try:
                    st = os.stat(name, dir_fd=fd, follow_symlinks=False)
                except FileNotFoundError:
                    return
                import stat as _s
                if _s.S_ISLNK(st.st_mode):
                    raise Rejected(f"enlace simbólico en el camino: {name!r}")
                if _s.S_ISDIR(st.st_mode):
                    shutil.rmtree(name, dir_fd=fd)
                else:
                    os.unlink(name, dir_fd=fd)
                return
            try:
                nfd = os.open(name, DIRFLAGS, dir_fd=fd)
            except FileNotFoundError:
                return
            except OSError as e:
                raise Rejected(f"componente no seguro {name!r}: {e}")
            os.close(fd)
            fd = nfd
    finally:
        os.close(fd)


def main(argv):
    if len(argv) != 3:
        print("uso: safe_rmtree.py ROOT RUTA", file=sys.stderr)
        return 1
    try:
        safe_remove(argv[1], argv[2])
    except Rejected as e:
        print(f"safe_rmtree: rechazado: {e}", file=sys.stderr)
        return 1
    except OSError as e:
        print(f"safe_rmtree: error: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
