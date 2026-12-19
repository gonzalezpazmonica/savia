---
version_bump: patch
section: Fixed
---

### Fixed

- Merge-sprint, modo de prueba 2: las pruebas del envoltorio de `gh` (tests/test-merge-sprint-gh-wrapper.bats) comparan ahora el contenido contra un `gh` de texto fuera de TMPDIR, usan un binario ELF ajeno y vigilan también `XDG_CONFIG_HOME`. El endurecimiento del script (entorno mínimo para el `gh` de prueba, rechazo de enlaces, binarios y copias del `gh` real) queda como parche propuesto para la operadora, porque `scripts/merge-sprint.sh` es una ruta protegida.
