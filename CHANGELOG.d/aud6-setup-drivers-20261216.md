---
version_bump: patch
section: Fixed
---

### Fixed

- Los instaladores de configuración local dejan la memoria en modo privado, verifican el backup antes de sobrescribir y fallan si `git config` falla. El generador de permisos retira lanzadores genéricos (`env`, `xargs`, `timeout`, `python`, `node`, `npx`, `find`, `awk`, `sed`, `source`), comodines tras `&&`/`||`, las asignaciones `VAR=*` sueltas (ahora solo `VAR=* ./gradlew *`) y `npm *` (ahora `npm test|run|ci|install`). El cierre de H2 es parcial: siguen abiertos `claude *`, `git -c …` bajo `git *` y la escritura con `tee`/`cp`/`mv` sobre scripts permitidos que después se ejecutan.
