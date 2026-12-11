---
version_bump: patch
section: Fixed
---

### Fixed

- LocalAI readiness: el JSON emite `verdict` (OK/WARN/FAIL) además de `overall`, así el hook de emergencia deja de registrar UNKNOWN, y `switchover` solo aparece si el veredicto no es FAIL.
