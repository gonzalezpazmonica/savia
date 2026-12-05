---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/ci-duration.sh` pedía el campo `jobs` a `gh run list` (no existe), tragaba el error y medía un caché vacío. Ahora recoge con `gh api actions/runs/<id>/jobs` (`scripts/ci-duration-report.py`), falla en voz alta si gh falla y no escribe dentro del repo. Nueva salida: por run, job y paso, mediana de CI verde y camino crítico de las N últimas PR fusionadas, y reparto preparación/ejecución del job BATS. Test con fixture sin red: `tests/bats/test-ci-duration-report.bats`.
