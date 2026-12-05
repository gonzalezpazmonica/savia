---
version_bump: patch
section: Fixed
---

### Fixed

- Registro de bloqueos de los guards TS (SE-510 AC-4, auditoría de mutación de #1647): un bloqueo de `edit`/`write` firmaba la constante `{"command": ""}` en vez de la ruta del fichero, así que todos compartían `cmd_hmac` y el opt-in guardaba una entrada vacía. Ahora `recordGuardBlock` manda la ruta, como el hook bash. Tests nuevos en `tests/test-se510-bloqueos-mutantes.bats` y `.opencode/plugins/__tests__/guard-blocks-mutantes.test.ts` matan 11 supervivientes de la suite de la PR.
