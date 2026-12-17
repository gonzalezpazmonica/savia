---
version_bump: minor
section: Fixed
---

### Fixed

- `scripts/spec-lifecycle.sh` confina la spec por ruta canónica: rechaza symlinks (también en directorios intermedios) y segmentos `..`; solo admite specs bajo `docs/propuestas/` o su carpeta hermana `docs/specs/`. Se integran los 8 tests independientes de Codex (`tests/codex/test-spec-lifecycle-codex.bats`).
- `APPROVED` exige `--approval-signature`: firma ed25519 (namespace `savia-spec-approval`) verificada contra `config/spec-approval-signers` de `origin/main`. Un nombre en `--approved-by` ya no es evidencia. El directorio temporal de la verificación se borra siempre.
- Tabla de transiciones cerrada: por ejemplo `PROPOSED → IMPLEMENTED` falla, y pasar al mismo estado es error. El estado actual debe ser canónico y el frontmatter único y cerrado.
- `scripts/specs-frontmatter-normalize.sh` sale con 1 ante un frontmatter sin cierre (campo `malformed` en el JSON).
- `scripts/spec-resolve.sh` devuelve `INVALID_REFERENCE` y código 2 ante un symlink.

### Acción pendiente de la operadora

`config/spec-approval-signers` no contiene ninguna clave. Hasta que la persona añada su clave pública por PR, ninguna spec podrá pasar a `APPROVED` por script (fail-closed, intencionado).
