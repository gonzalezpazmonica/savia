---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/validate-ci-local.sh`: el directorio temporal ya no cae a la ruta fija `/tmp/ci-$$` si `mktemp -d` falla; aborta con salida 2. Cierra el caso nuevo que el lint de rutas fijas (#1718) detectó tras integrar main, y recorta su entrada obsoleta de la lista base.
