---
version_bump: patch
section: Added
---

### Added

- `scripts/lint-dato-en-programa.sh`: lint de todo el repo (scripts/, .claude/hooks/, projects/*/scripts) para la regla «un dato nunca forma parte del texto de un programa» (lecciones L2 y L3). Marca `python3 -c "…$x…"`, `bash -c "…$x…"`/`sh -c`, `eval` con `$` y `source <(…$…)`; informa de cuántos ficheros analizó (L8) y falla cerrado (salida 2) si no puede leer algo. Lista base congelada en `scripts/lint-dato-en-programa.baseline` (409 entradas: 326 L2-python-c, 24 L3-shell-c, 59 L3-eval, 0 L3-source) con clave fichero + texto normalizado; una entrada que ya no casa solo avisa. Tests en `tests/test-lint-dato-en-programa.bats`.
- El lint corre en la CI: es una fila de la tabla que ejecuta `validate-ci-local.sh --fresh-only` (paso «Generated artifacts fresh»), así que una PR con un `python3 -c "…$x…"` nuevo falla antes de fusionarse. La misma fila comprueba que la lista base solo encoge (`--baseline-shrinks-from origin/main`): añadirle una entrada para tapar un caso nuevo también falla.
- El lint arranca Python con `-I` (un `re.py` en el directorio actual ya no le cambia el código) y detecta además `zsh|dash|ksh -c`, opciones largas o con argumento antes de `-c` (`bash --norc -c`, `python3 -W ignore -c`) y `command eval`/`builtin eval`. La cabecera declara lo que queda fuera (perl/node/ruby `-e`, ficheros fuera de las tres rutas).
