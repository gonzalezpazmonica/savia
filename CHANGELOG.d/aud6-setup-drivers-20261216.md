---
version_bump: patch
section: Fixed
---

### Fixed

- Los instaladores de configuración local dejan la memoria en modo privado, verifican el backup antes de sobrescribir y fallan si `git config` falla. El generador de permisos ya no incluye lanzadores genéricos (`env`, `xargs`, `timeout`, `python`, `node`, `npx`, `find`, `awk`, `sed`, `source`) ni comodines tras `&&`/`||`, que permitían ejecutar cualquier orden.
