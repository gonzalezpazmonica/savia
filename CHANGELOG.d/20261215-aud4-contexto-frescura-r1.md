---
version_bump: patch
section: Fixed
---

### Fixed

- `context-snapshot.sh save` en HEAD desacoplado guardaba `"branch": ""` y `load` lo daba por obsoleto (`git branch --show-current` devuelve cadena vacía con rc 0). Ahora guarda `detached`. Dos tests nuevos en `tests/test-context-freshness-fail-closed.bats` (HEAD desacoplado y contrato `--file` de erosión: un solo snapshot → exit 2).
