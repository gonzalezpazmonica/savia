---
version_bump: patch
section: Fixed
---

### Fixed

- Enterprise (auditoría independiente 2026-12-16): `audit-search.sh` valida `--since` y `--limit` antes de montar el SQL (cerraba una inyección); el trigger de auditoría redacta claves sensibles (`audit_redact`) antes de guardar filas; el colector de evidencias marca como no recopilado y falla si una copia falla.
- Enterprise (revisión Codex, ronda 2): `audit_redact` redacta por subcadena y de forma recursiva (la GUC solo amplía); `audit_log` con `REVOKE ALL`, lectura solo para `savia_audit_reader`, RLS forzada e inserción solo vía trigger `SECURITY DEFINER`; el colector aísla por tenant (no copia fuentes globales a un tenant concreto) y valida el slug.
