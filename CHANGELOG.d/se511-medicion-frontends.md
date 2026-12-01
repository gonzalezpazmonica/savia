---
version_bump: minor
section: Added
---

### Added

- SE-511: `scripts/context-fixed-measure.sh --frontends` mide en una ejecución el contexto fijo por turno de Claude Code y OpenCode, con desglose por fichero, total por frontend y dos métodos de token (caracteres / 4 y proxy calibrado caracteres / 2,2, error −3,0 %..+5,1 % frente al proveedor). Cuenta, solo con etiqueta y cifras, el perfil, la memoria externa, la memoria auto de Claude Code (200 primeras líneas) y los ficheros de usuario de cada frontend. Línea base en `docs/evidence/SE-511-linea-base-frontends-20261201.md`: 16.170 (Claude Code) y 34.687 (OpenCode).

### Fixed

- `context-fixed-measure.sh --local`: un import gitignored detrás de un enlace simbólico a fuera de la raíz (la memoria externa) ya no da error; git devuelve 128 para esas rutas y ahora se mira si algún directorio padre está ignorado.
