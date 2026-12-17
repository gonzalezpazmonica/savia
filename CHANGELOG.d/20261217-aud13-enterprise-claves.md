---
version_bump: patch
section: Fixed
---

### Fixed

- Enterprise (auditoría independiente 2026-12-16): `audit-search.sh` valida `--since` y `--limit` antes de montar el SQL (cerraba una inyección); el trigger de auditoría redacta claves sensibles (`audit_redact`) antes de guardar filas; el colector de evidencias marca como no recopilado y falla si una copia falla.
- Enterprise (revisión Codex, ronda 2): `audit_redact` redacta por subcadena y de forma recursiva (la GUC solo amplía); `audit_log` con `REVOKE ALL`, lectura solo para `savia_audit_reader`, RLS forzada e inserción solo vía trigger `SECURITY DEFINER`; el colector aísla por tenant (no copia fuentes globales a un tenant concreto) y valida el slug.
- Enterprise (revisión independiente, ronda 3): la retención del rastro vuelve a funcionar con RLS forzada (rol `savia_audit_purger`; `audit-purge.sh` falla si borra menos de lo contado en vez de dar 0 en silencio); `audit-search.sh` exige `--tenant` y lo fija en la sesión; el informe de cumplimiento busca la evidencia del tenant pedido (antes mezclaba tenants); la redacción ya no tapa `author`; solo quien instala puede insertar filas de rastro y la migración reemplaza la política antigua.
- Enterprise (revisión independiente, ronda 4): la política de `savia_audit_purger` pasa de `FOR ALL` a dos (`FOR SELECT` y `FOR DELETE`), de modo que un miembro del rol con `GRANT ALL` ya no puede insertar ni actualizar el rastro; `audit-search.sh` falla con mensaje claro si el rol conectado no es lector (antes devolvía `(0 rows)`); la documentación de la primitiva queda alineada con el rol, el `GRANT ... WITH SET TRUE` y `--tenant` obligatorio.
