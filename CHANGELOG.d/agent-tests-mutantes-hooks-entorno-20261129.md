---
version_bump: patch
section: Changed
---

### Changed

- Tests de la carga del fichero `.env` (#1681): `tests/test-hooks-entorno-integro-mutantes.bats` mata los 15 mutantes de la auditoría (lista cerrada de claves, comparación exacta, primera aparición gana, `.env` ausente o ilegible y tier del hook). Evidencia en `docs/evidence/mutacion/20261129-pr1681.md`. No cambia código de producción.
