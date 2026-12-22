---
version_bump: patch
section: Fixed
---

### Fixed

- El selector de tests de CI deja de dar por buenos casos en que no sabe qué cambió la PR (auditoría externa de Codex, 2026-12-11).
  - `ci-select-bats.sh`: si falla `git diff` o no hay base común con la rama destino, pide la suite completa (`FULL`, código 1) en vez de ejecutar solo los tests básicos. Lee las rutas con `-z`, así un nombre con salto de línea no se parte. Si el nombre de una suite propia lleva caracteres que un shell interpretaría (`$`, comillas, espacios, saltos), pide `FULL` en vez de devolverlo.
  - `ci-changed-suites.sh`: opción `--nul` para entregar las rutas separadas por NUL.
  - `ci-run-suites.sh`: una suite que se le entrega y no existe cuenta como fallo; antes se omitía y la CI salía en verde.
  - `ci.yml`, paso «Run selected BATS tests»: la selección llega al paso como variable de entorno `SELECTED_TESTS` (ya no se interpola en el código del shell) y la lista de suites propias, como fichero separado por NUL leído con `mapfile -d ''`.
  - Tests: 7 casos nuevos en `tests/test-ci-select-suites-propias.bats` (incluido el fallo de `git diff` con merge-base válido y en la reserva `HEAD~1`) y 8 mutantes más en `scripts/ci-selector-propias-mutantes.sh`.
