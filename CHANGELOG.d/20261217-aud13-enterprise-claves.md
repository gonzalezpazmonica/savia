---
version_bump: patch
section: Fixed
---

### Fixed

- Enterprise (auditoría independiente 2026-12-16): `audit-search.sh` valida `--since` y `--limit` antes de montar el SQL (cerraba una inyección); el trigger de auditoría redacta claves sensibles (`audit_redact`) antes de guardar filas; el colector de evidencias marca como no recopilado y falla si una copia falla.
