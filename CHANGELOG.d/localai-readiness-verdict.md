---
version_bump: patch
section: Fixed
---

### Fixed

- LocalAI readiness: el JSON emite `verdict` (OK/WARN/FAIL) además de `overall`, así el hook de emergencia deja de registrar UNKNOWN, y `switchover` en JSON solo aparece con veredicto OK. El modo texto no cambia: imprime las órdenes con OK o WARN y nunca con FAIL.
