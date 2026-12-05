---
version_bump: patch
section: Fixed
---

### Fixed

- Seguridad: `prompt-injection-guard.sh` ya no da paso con stdin vacío (fail-closed rc=2; solo una invocación interactiva con tty pasa).
- Los README de las 10 lenguas cuentan 140 skills (el invariante CAPABILITY_COUNT_MISMATCH rompía `test-workspace.sh`, AC-7.3f/7.4b/7.4c).
- `setup-savia-remote.sh` no fija un nombre de persona como usuario por defecto.
