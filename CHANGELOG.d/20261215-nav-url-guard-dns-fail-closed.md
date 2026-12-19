---
version_bump: patch
section: Fixed
---

### Fixed

- `nav_url_guard.py` (revisión independiente de Codex, PR #1809, P2 bloqueante): un host que no resolvía en DNS se aceptaba sin verificar. Ahora se rechaza (fail-closed); sin red, el browser daemon no arranca con URLs de navegación configuradas.
