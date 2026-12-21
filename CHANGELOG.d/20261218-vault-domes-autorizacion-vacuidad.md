---
version_bump: minor
section: Fixed
---

### Fixed

- `vault_domes` filtra las cúpulas por los permisos de lectura de quien pregunta y falla cerrado: nunca devuelve una lista vacía si el registro tenía cúpulas activas (error explícito por denegación ACL o por cúpula desaparecida). El diseño (`projects/savia-vaults/docs/diseno-vault-domes-acl-cuota.md`) separa permiso y cuota y lleva un test contractual.
- El detector de gates vacíos (SE-468 AC5) cubre «Evals CI Gate».
