---
version_bump: patch
section: Fixed
---

### Fixed

- `session-init.sh`: el nombre del nido y la ruta del workspace ya no se escriben sin escape en el fichero de entorno (auditoría independiente, hallazgo 3). Las asignaciones usan `printf %q`, el nido debe casar `[A-Za-z0-9._-]+` o no se exporta (sin abortar el arranque), y la salida JSON se serializa con jq (hallazgo 5) en vez de `printf` manual. Un nido con nombre inválido tampoco llega al contexto del modelo. El hallazgo 5 se refuta en parte: la tarea del registro no llega a la salida; el JSON inválido venía de rama y nido con comillas. Tests en `tests/test-session-init-escape.bats`, portables (mktemp bajo `TMPDIR`).
