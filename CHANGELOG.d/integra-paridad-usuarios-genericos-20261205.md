---
version_bump: patch
section: Fixed
---

### Fixed

- La lista de usuarios genéricos del Check 10 de `scripts/confidentiality-scan.sh` es la única fuente (`HOME_GENERIC_USERS`); `tests/structure/test-script-safety.bats` la lee de ahí y `SAVIA_HOME_USER` quita solo la entrada exacta (antes borraba subcadenas). Arregla el rojo de `test-render-unit.bats` y el comentario obsoleto del escáner.
