---
version_bump: patch
section: Fixed
---
- Validación de enteros antes de aritmética: `overnight-sprint-loop.sh` renombra su `_require_uint` local (otra firma, con mínimo) a `_check_uint_range` y valida también `min`/`max`, de modo que `scripts/lib/uint.sh` vuelve a ser la única definición; `loop-budget-check.sh` valida `--update-tokens`, el tope y el total con la regex cerrada a la vista del linter; `resolve-pr-conflicts.sh` exige números en las líneas de cabecera del CHANGELOG (antes un `sed` con valor vacío); `primer-arranque-mac.sh` exige que entradas y salidas de audio sean dígitos. Rojo en la suite nocturna: `test-uint-lib` y `test-lint-aritmetica-sin-uint` (9 hallazgos nuevos del linter, lista base sin tocar).
