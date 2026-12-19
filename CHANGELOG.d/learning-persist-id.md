---
version_bump: patch
section: Fixed
---

### Fixed

- learning-persist.sh valida el `id` de la propuesta antes de formar la ruta en la cúpula (`[A-Za-z0-9._-]`, sin `..`) y rechaza una carpeta `learning/` o nota destino que sea enlace simbólico: un `id: ../x` ya no escribe fuera de `learning/`
- El `evidence_hash` debe ser sha256 hex (prefijo `sha256:` opcional) y se compara de forma literal: un hash `.*` ya no da por persistida cualquier lección
