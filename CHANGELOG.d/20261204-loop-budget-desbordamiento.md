---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/loop-budget-check.sh` falla cerrado ante desbordamiento aritmético: el tope, el total y el incremento admiten como máximo 15 cifras significativas y el total resultante se acota antes de escribir. Antes, `18446744073709551616` valía 0 en la aritmética de Bash y `--update-tokens` podía guardar un total subestimado. Tests: T16-T20 de `tests/test-se228-s4-loop-budget.bats` (T16-T19 rojos antes, verdes después).
