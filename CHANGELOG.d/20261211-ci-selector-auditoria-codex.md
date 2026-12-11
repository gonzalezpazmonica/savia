---
version_bump: patch
section: Fixed
---

### Fixed

- El selector de tests de CI deja de dar por buenos casos en que no sabe qué cambió la PR (auditoría externa de Codex, 2026-12-11).
  - `ci-select-bats.sh`: si falla `git diff` o no hay base común con la rama destino, pide la suite completa (`FULL`, código 1) en vez de ejecutar solo los tests básicos. Lee las rutas con `-z`, así un nombre con salto de línea no se parte. Si el nombre de una suite propia lleva caracteres que un shell interpretaría (`$`, comillas, espacios, saltos), pide `FULL` en vez de devolverlo.
  - `ci-changed-suites.sh`: opción `--nul` para entregar las rutas separadas por NUL.
  - `ci-run-suites.sh`: una suite que se le entrega y no existe cuenta como fallo; antes se omitía y la CI salía en verde.
  - Pendiente de la operadora (toca `.github/`): el paso «Run selected BATS tests» de `ci.yml` aún interpola la salida del selector en el código del shell. El parche está en la marca de fin del trabajo.
  - Tests: 5 casos nuevos en `tests/test-ci-select-suites-propias.bats` y 7 mutantes más en `scripts/ci-selector-propias-mutantes.sh`.
