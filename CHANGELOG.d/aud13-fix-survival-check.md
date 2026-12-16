---
version_bump: patch
section: Fixed
---

### Fixed

- `fix-survival-check.sh`: un fix eliminado a mano (sin `git revert`) ya no cuenta como superviviente; se comprueba que alguna línea añadida por el fix sigue en la rama (motivo `change no longer present`). Una ref inexistente o un `git log` fallido salen con código 2 y error JSON en vez de tasa 1.0 (auditoría Codex 2026-12-16).
