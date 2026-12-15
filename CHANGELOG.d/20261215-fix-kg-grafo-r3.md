---
version_bump: patch
section: Fixed
---

### Fixed

- KG: `kg-export.sh export` aborta con error claro (`cannot invalidate previous snapshot`) si no puede borrar el snapshot previo (p. ej. directorio sin escritura), en vez de ignorar el fallo de `rm` y dejar un snapshot antiguo pasando por bueno.
