---
version_bump: patch
section: Fixed
---

### Fixed

- La CI de una PR ejecuta las suites que la propia PR añade o modifica. Medido sobre las 30 últimas PR fusionadas: en 29 la CI no ejecutó la suite que la PR tocaba, porque `ci-select-bats.sh` solo mira `tests/bats/` y una suite modificada no se autoseleccionaba.
  - `scripts/ci-changed-suites.sh`: lista los `.bats` (cualquier carpeta de `tests/`) y `tests/python/test_*.py` añadidos o modificados; una suite borrada no sale.
  - `scripts/ci-select-bats.sh`: autoselecciona las suites propias de `tests/bats/`.
  - `scripts/ci-run-suites.sh`: ejecuta suites exigidas; un skip cuenta como fallo. Las `.py` van con `pytest` (con `PYTHONPATH=scripts`), que cubre las suites estilo pytest que `unittest` daba por vacías (rc 5); cero tests ejecutados es fallo. `ci-changed-suites.sh` rechaza opciones desconocidas.
  - Las suites asíncronas de `tests/python/test_automations_*` necesitan `pytest-asyncio`, que el lock de CI no trae: hasta añadirlo, una PR que las toque fallará en este paso con un mensaje explícito.
  - `ci.yml`: paso nuevo en el job existente «BATS Hook Tests» para las suites propias de fuera de `tests/bats/`. No hay job nuevo ni cambian los checks exigidos.
  - Tests: `tests/test-ci-select-suites-propias.bats` (21 casos) y `scripts/ci-selector-propias-mutantes.sh` (12 mutantes, todos muertos). Con `CI_PYTHON` se apunta a un intérprete con pytest si el del sistema no lo trae.
