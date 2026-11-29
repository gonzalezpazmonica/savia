---
version_bump: patch
section: Added
---

### Added

- `scripts/lint-dato-en-filtro.sh`: lint de las clases L4 (dato interpolado en el programa de `sed "s/…/$x/"`, `awk "…$x…"` o `jq "…$x…"`) y L5 (JSON montado con `printf '{…%s…}'` o `echo "{…$x…}"`) en `scripts/`, `.claude/hooks/` y `projects/*/scripts`. Una línea `fichero:línea:clase:texto` por hallazgo nuevo, conteo de ficheros analizados (L8) y salida 0/1/2. Los 371 hallazgos de main quedan congelados en `scripts/lint-dato-en-filtro.baseline` (L4-sed 78, L4-awk 13, L4-jq 20, L5-echo 97, L5-printf 163; incluye `merge-sprint.sh:341`); una entrada que ya no casa da aviso, no fallo. Tests en `tests/test-lint-dato-en-filtro.bats`.
