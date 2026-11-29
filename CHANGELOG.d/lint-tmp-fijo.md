---
version_bump: patch
section: Added
---

### Added

- `scripts/lint-tmp-fijo.sh`: lint de repo (scripts/, .claude/hooks/, projects/*/scripts) que impide rutas fijas nuevas en `/tmp` como destino de escritura: `>`, `>>`, `tee`, `mkdir`, `touch`, destino de `cp`/`mv`, `curl -o`, `tar c…f`, `sed -i`, `open(…, 'w')` en Python (incrustado o en `.py`) y variables asignadas a `/tmp/<nombre>` o `${TMPDIR:-/tmp}/<nombre>` que luego se escriben. Con o sin `$$`, que es predecible. No marca `mktemp`, `$(mktemp -d)/x`, comentarios ni mensajes. Informa de cuántos ficheros analizó (L8) y falla cerrado (salida 2) si no puede leer algo. Lista base congelada en `scripts/lint-tmp-fijo.baseline` (57 entradas, clave fichero + texto normalizado); las de #1704 solo avisan cuando dejan de casar. Tests en `tests/test-lint-tmp-fijo.bats`.
