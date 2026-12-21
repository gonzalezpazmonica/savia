---
version_bump: patch
section: Fixed
---

### Fixed

- SE-395 shadow: si el rastro de auditoría falla al escribir (disco lleno, permisos), `runShadow` sigue devolviendo la respuesta de la búsqueda ya calculada en lugar de perderla. Un test nuevo lo cubre.
