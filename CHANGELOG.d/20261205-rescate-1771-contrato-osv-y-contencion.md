---
version_bump: patch
section: Fixed
---

### Fixed

- PR 1771, revisión r2: `test-se466-dependency-gate-ci.bats` exigía 143 excepciones y contradecía la poda a 40. Pasa al contrato vigente (línea base = subconjunto sin duplicados de los 143 avisos del 2026-11-28; la carga estricta devuelve exactamente las excepciones del JSON). Se retira de `test-validate-ci-fresh.bats` la prueba de «sobrantes: 0» que consultaba OSV por red dentro del check obligatorio (la mide el job Dependency Audit) y `grep -c "143"` pasa a buscar la frase «los 143 avisos».
- `scripts/ci-selector-propias-mutantes.sh`: si `require_contained` falla, el script aborta con rc 2; antes solo omitía el borrado y seguía con `mkdir` y `cp` por el enlace.
- `scripts/path-contain-lint.sh --base-ref REF`: la lista base `path-contain.baseline` no puede crecer respecto a REF (falla cerrado si REF es ilegible).
