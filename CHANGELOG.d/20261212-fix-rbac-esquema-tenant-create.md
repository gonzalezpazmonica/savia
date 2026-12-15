---
version_bump: patch
section: Fixed
---

### Fixed

- RBAC de tenants: `rbac-manager.sh` ahora lee las listas multilínea que escribe `tenant-create.sh` (antes, tras crear un tenant y dar admin, la comprobación seguía denegando). `grant` relee el fichero tras escribir y falla con un mensaje claro si el cambio no queda reflejado (por ejemplo, un rol que no existe), en vez de devolver éxito. `revoke` hace la misma relectura como defensa, pero sobre un rol inexistente sigue devolviendo 0 (no hay nada que retirar) y esa relectura no tiene test propio. Pendiente: `tenant-create.sh --admin-user` escribe `admin_user` en `rbac.yaml` y el gestor no lo lee, así que ese usuario no es admin hasta que se le hace `grant`.
