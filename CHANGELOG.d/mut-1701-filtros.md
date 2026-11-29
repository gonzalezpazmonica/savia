---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/knowledge-lint.sh --fix` anunciaba «FIXED: Removed orphan entry» aunque no hubiera podido reemplazar `MEMORY.md` (carpeta sin escritura): el fallo de `mv` no se comprobaba. Ahora solo anuncia el arreglo si el reemplazo se hizo; si no, registra el error y borra el temporal. Suite nueva `tests/test-pr1701-filtros-mutantes.bats` (11 tests) que mata los 14 supervivientes no equivalentes de la auditoría de mutación de #1701 y #1665 (`docs/evidence/mutacion/pr1701-filtros.md`).
