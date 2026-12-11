---
version_bump: patch
section: Fixed
---

### Fixed

- Company repo: el rol que se pasa a `connect` ya no puede ejecutar órdenes al guardarse en la configuración (se valida contra una lista cerrada y la configuración se escribe sin `sed`).
- Company repo: un repo clonado con enlaces simbólicos (`README.md`, `company/`…) ya no consigue que `create`, `user-folders` ni las escrituras por rama escriban fuera de su directorio.
- Company repo: el filtro de privacidad revisa ahora todo el contenido de la rama que se va a publicar (antes solo `inbox/unread` y `documents`), incluido el historial aún no publicado; `sync` trae primero, escanea el commit exacto y publica ese mismo commit. Sin escáner o sin rama, se bloquea.
- Company repo: `ensure-orphan` funciona en un repo recién inicializado y `test-company-repo.sh` deja de ocultar errores y de dar por buenos pasos que fallaban; se añaden casos negativos.
