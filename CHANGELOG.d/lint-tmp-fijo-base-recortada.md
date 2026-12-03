---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/lint-tmp-fijo.baseline`: recortadas las 10 entradas obsoletas de `scripts/pr-plan-gates.sh` y `scripts/resolve-pr-conflicts.sh` (arregladas en #1704). Con ellas, una reversión de #1704 pasaba el lint como «conocida». Nuevo test que falla si la lista base contiene una entrada que no casa con ningún hallazgo actual.
- `scripts/validate-ci-local.sh`: el `trap` de limpieza se arma antes del `mkdir` del temporal. La cabecera del lint declara lo que no detecta.
