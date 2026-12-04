---
version_bump: patch
section: Fixed
---

### Fixed

- La CI de una PR ejecuta las suites que la propia PR añade o modifica. Medido sobre las 30 últimas PR fusionadas: en 29 la CI no ejecutó la suite que la PR tocaba, porque `ci-select-bats.sh` solo mira `tests/bats/` y una suite modificada no se autoseleccionaba.
  - `scripts/ci-changed-suites.sh`: lista los `.bats` (cualquier carpeta de `tests/`) y `tests/python/test_*.py` añadidos o modificados; una suite borrada no sale.
  - `scripts/ci-select-bats.sh`: autoselecciona las suites propias de `tests/bats/`.
  - `scripts/ci-run-suites.sh`: ejecuta suites exigidas; un skip cuenta como fallo.
  - `ci.yml`: paso nuevo en el job existente «BATS Hook Tests» para las suites propias de fuera de `tests/bats/`. No hay job nuevo ni cambian los checks exigidos.
  - Tests: `tests/test-ci-select-suites-propias.bats` (14 casos) y `scripts/ci-selector-propias-mutantes.sh` (9 mutantes, todos muertos).
