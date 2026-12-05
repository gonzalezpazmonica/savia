---
version_bump: patch
section: Fixed
---

### Fixed

- El lint de contención de rutas (`scripts/path-contain-lint.sh`) vuelve a pasar tras la integración con main: `ci-preflight-clean.sh` y `ci-selector-propias-mutantes.sh` comprueban con `require_contained` la ruta antes de su `rm -rf`, en vez de ampliar la lista base, que solo debe encoger. `lint-tmp-fijo.sh` ya no cita un `rm -rf` literal en su comentario de cabecera. La suite de `ci-preflight-clean` copia la librería `lib/path-contain.sh` en su repo de prueba.
