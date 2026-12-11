---
version_bump: patch
section: Fixed
---

### Fixed

- Seguridad (auditoría externa de instaladores): `savia-install.sh` descarga Node a un directorio `mktemp -d` propio (0700) y lo borra al terminar, en vez del nombre fijo `/tmp/savia-node.tar.xz`, que `curl -o` seguía si otro usuario plantaba un symlink. `install-prepush-hook.sh` inserta la ruta del gate en el wrapper con `printf %q`, de modo que `$()` o backticks en la ruta no se ejecutan en cada push. No se añade SHA del tarball de Node ni se fija pip: requieren fijar versiones (decisión aparte).
