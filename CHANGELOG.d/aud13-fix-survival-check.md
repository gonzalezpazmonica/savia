---
version_bump: patch
section: Fixed
---

### Fixed

- `fix-survival-check.sh`: un fix eliminado a mano (sin `git revert`) ya no cuenta como superviviente; se comprueba que alguna línea añadida por el fix sigue en la rama (motivo `change no longer present`). Una ref inexistente o un `git log` fallido salen con código 2 y error JSON en vez de tasa 1.0 (auditoría Codex 2026-12-16).
- `fix-survival-check.sh` (revisión r1): rutas con espacio o no ASCII ya no dan un falso «eliminado»; las líneas triviales (`fi`, `done`, puntuación) no cuentan como presencia; un fallo interno de `git show` o de Python sale con código 2 en vez de leerse como presente/eliminado. Los tests sobre el repo real usan `--branch HEAD` porque el CI de PR no tiene `main` local.
