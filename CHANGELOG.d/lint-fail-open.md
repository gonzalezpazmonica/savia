---
version_bump: patch
section: Added
---

### Added

- `scripts/lint-fail-open.sh`: lint de todo el repo (scripts/, .claude/hooks/, projects/*/scripts; shell y Python) para la clase L10, fail-open (un error o un valor inesperado se lee como «pasa»). Marca FO1 (`cmd || true` seguido en 5 líneas de una lectura de `$?` o de `rc`/`*_rc`, también sin `$` en aritmética: `(( rc ))`, `[[ rc -ne 0 ]]`), FO2 (defecto permisivo en jq: `// "ALLOW"`, `// "pass"`, `// true`), FO3 (rama `case` que junta ALLOW o PASS con `*`) y FO4 (manejador `except` con solo `pass` en ficheros de guard, gate o check; también con la cabecera partida en varias líneas). Informa de cuántos ficheros analizó (L8) y falla cerrado (salida 2) si no puede leer o inspeccionar algo, también un directorio versionado sin permiso; los versionados borrados del árbol se cuentan aparte (`OMITIDOS`). Lista base congelada en `scripts/lint-fail-open.baseline` (43 entradas: 17 FO1, 1 FO2, 1 FO3, 24 FO4) con clave fichero + texto normalizado; una entrada que ya no casa solo avisa. Tests en `tests/test-lint-fail-open.bats`.
- El lint corre en CI como comprobación 13 de `scripts/ci-extended-checks.sh` (job obligatorio `bats-tests`): un fail-open nuevo fuera de la lista base hace fallar la CI. Python se lanza con `-I` (un `subprocess.py` en el directorio actual o en `PYTHONPATH` ya no lo apaga con salida 0), git con `core.fsmonitor=false` (la configuración de una raíz ajena no ejecuta nada) y los enlaces simbólicos y demás no regulares se cuentan en `NO_REGULARES` en vez de desaparecer sin aviso.
