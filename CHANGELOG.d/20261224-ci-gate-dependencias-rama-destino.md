---
version_bump: patch
section: Changed
---

### Changed

- El gate de dependencias de la CI (job `dependency-audit` de `ci.yml`) ejecuta la versión del auditor que tiene la rama destino. Sigue comprobando lo mismo, con el mismo nombre de job y los mismos permisos. Un cambio del propio auditor empieza a aplicarse en ese job cuando ya está en la rama destino.
