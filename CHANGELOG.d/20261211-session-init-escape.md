---
version_bump: patch
section: Fixed
---

### Fixed

- `session-init.sh`: el nombre del nido y la ruta del workspace ya no se escriben sin escape en el fichero de entorno (auditoría independiente, hallazgo 3). Las asignaciones usan `printf %q`, el nido debe casar `[A-Za-z0-9._-]+` o no se exporta (sin abortar el arranque), y la salida JSON se serializa con jq (hallazgo 5) en vez de `printf` manual. Tests en `tests/test-session-init-escape.bats`.
