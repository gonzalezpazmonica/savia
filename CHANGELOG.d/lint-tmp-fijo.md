---
version_bump: patch
section: Added
---

### Added

- `scripts/lint-tmp-fijo.sh`: lint de repo (scripts/, .claude/hooks/, projects/*/scripts) que impide rutas fijas nuevas en `/tmp` como destino de escritura: `>`, `>>`, `tee`, `mkdir`, `touch`, destino de `cp`/`mv`, `curl -o`, `tar c…f`, `sed -i`, `dd of=`, `sort -o`, destino de `rsync`, `git worktree add`, `open(…, 'w')` en Python (incrustado o en `.py`) y variables asignadas a `/tmp/<nombre>` o `${TMPDIR:-/tmp}/<nombre>` que luego se escriben. Con o sin `$$`, que es predecible. No marca `mktemp`, `$(mktemp -d)/x`, comentarios ni mensajes. Informa de cuántos ficheros analizó (L8) y falla cerrado (salida 2) si no puede leer algo. Lista base congelada en `scripts/lint-tmp-fijo.baseline` (clave fichero + texto normalizado); una entrada que deja de casar con el árbol hace fallar el lint (salida 1, `OBSOLETA:`), así que la lista base solo se recorta. Se ejecuta en cada PR como fila de `validate-ci-local.sh --fresh-only` (paso «Generated artifacts fresh» de la CI) y en `--quick`. Python con `-I` (un módulo plantado en el directorio actual no se importa) y salida en orden estable fuera de git. Tests en `tests/test-lint-tmp-fijo.bats` y `tests/test-validate-ci-fresh.bats`. Fuera de alcance: `/var/tmp`, `/dev/shm` y `$TMPDIR/<fijo>` sin valor por defecto.
