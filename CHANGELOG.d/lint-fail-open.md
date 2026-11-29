---
version_bump: patch
section: Added
---

### Added

- `scripts/lint-fail-open.sh`: lint de todo el repo (scripts/, .claude/hooks/, projects/*/scripts; shell y Python) para la clase L10, fail-open (un error o un valor inesperado se lee como «pasa»). Marca FO1 (`cmd || true` seguido en 5 líneas de una lectura de `$?` o de `rc`/`*_rc`, también sin `$` en aritmética: `(( rc ))`, `[[ rc -ne 0 ]]`), FO2 (defecto permisivo en jq: `// "ALLOW"`, `// "pass"`, `// true`), FO3 (rama `case` que junta ALLOW o PASS con `*`) y FO4 (manejador `except` con solo `pass` en ficheros de guard, gate o check; también con la cabecera partida en varias líneas). Informa de cuántos ficheros analizó (L8) y falla cerrado (salida 2) si no puede leer o inspeccionar algo, también un directorio versionado sin permiso; los versionados borrados del árbol se cuentan aparte (`OMITIDOS`). Lista base congelada en `scripts/lint-fail-open.baseline` (43 entradas: 17 FO1, 1 FO2, 1 FO3, 24 FO4) con clave fichero + texto normalizado; una entrada que ya no casa solo avisa. Tests en `tests/test-lint-fail-open.bats`.
