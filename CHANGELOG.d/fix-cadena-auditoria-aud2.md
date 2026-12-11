---
version_bump: patch
section: Fixed
---

### Fixed

- Cadenas de auditoría: el ledger de intercambio recalcula el hash de cada fila, con clave local toda fila debe ir firmada, los append concurrentes ya no duplican números de secuencia, los identificadores con rutas se rechazan, un ledger de intercambio vacío falla y la verificación incluye las cadenas archivadas.
