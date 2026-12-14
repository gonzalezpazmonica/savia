---
version_bump: patch
section: Fixed
---

### Fixed

- Auditoría de egreso: el auxiliar `scripts/block-pat-file-write.sh` lee el mismo JSON que el hook, bloquea si la entrada es inválida y ya no muestra lo que recibe por stdin; aplica también la regla de nombres con `token` o `secret`.
- Auditoría de egreso: el hook `block-pat-file-write.sh` bloquea cuando la entrada está vacía, truncada o sin ruta textual, o falta `jq`; solo `SAVIA_PAT_BLOCK=off` lo desactiva; dentro de un repositorio manda Git (un directorio `secrets` no ignorado ya no es excepción) y las rutas se resuelven antes de decidir. El cambio del hook va como parche aparte porque `.claude/hooks/` no se edita desde los trabajadores.
- Tests de `test-jwt-sunset-migration.bats` actualizados al contrato fail-closed (antes aceptaban entrada vacía o inválida y `ON` como desactivar).
