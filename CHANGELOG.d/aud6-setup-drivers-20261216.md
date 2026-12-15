---
version_bump: patch
section: Fixed
---

### Fixed

- Los instaladores de configuración local dejan la memoria en modo privado, verifican el backup antes de sobrescribir y fallan si `git config` falla. El generador de permisos retira lanzadores genéricos (`env`, `xargs`, `timeout`, `python`, `node`, `npx`, `find`, `awk`, `sed`, `source`), comodines tras `&&`/`||`, toda asignación `VAR=*` inicial (incluida `VAR=* ./gradlew *`, que dejaba ejecutar cualquier orden) y `npm *` (ahora `npm test|run|ci|install`). El cierre de H2 es parcial: siguen abiertos `claude *`, `git -c …` y `git config alias` bajo `git *`, `pip install git+https://…` bajo `pip *`, `gh alias set --shell` y `gh extension install` bajo `gh *`, `export PATH=…` con escritura de un binario plantado, y la escritura con `tee`/`cp`/`mv` sobre scripts permitidos que después se ejecutan.
