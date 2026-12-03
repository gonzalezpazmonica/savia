---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/lint-tmp-fijo.baseline`: recortadas las 10 entradas obsoletas de `scripts/pr-plan-gates.sh` y `scripts/resolve-pr-conflicts.sh` (arregladas en #1704). Con ellas, una reversión de #1704 pasaba el lint como «conocida». Nuevo test que falla si la lista base contiene una entrada que no casa con ningún hallazgo actual.
- `scripts/validate-ci-local.sh`: el `trap` de limpieza se arma antes del `mkdir` del temporal. La cabecera del lint declara lo que no detecta.
- `scripts/lint-tmp-fijo.sh`: una entrada obsoleta de la lista base (la que ya no casa con nada en el árbol) hace salir al lint con 1 e imprime `OBSOLETA: fichero texto` y un ERROR que pide borrarla; antes era un AVISO por stderr que la CI descartaba. Lo hace cumplir la CI a través de la fila de `validate-ci-local.sh --fresh-only --quick` («Generated artifacts fresh»). La suite `tests/test-lint-tmp-fijo.bats` no se ejecuta en CI y no es lo que lo impone. Tests nuevos: entrada obsoleta falla el lint y la fila; la lista base real de la cabeza pasa.
