---
version_bump: patch
section: Fixed
---

### Fixed

- RBAC de tenants: `rbac-manager.sh` ahora lee las listas multilínea que escribe `tenant-create.sh` (antes, tras crear un tenant y dar admin, la comprobación seguía denegando). `grant` y `revoke` releen el fichero tras escribir y fallan con un mensaje claro si el cambio no queda reflejado (por ejemplo, un rol que no existe), en vez de devolver éxito.
