---
version_bump: patch
section: Changed
---

### Changed

- `scripts/derived.sh migration-check` lee las comprobaciones obligatorias de `main` por `repos/{repo}/branches/main`, que no requiere permisos de administración. Falla cerrado (salida 2) si la respuesta falta, está vacía, no se entiende, la rama no está protegida o no exige ninguna comprobación.
