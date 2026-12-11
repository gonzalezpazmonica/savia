---
version_bump: patch
section: Fixed
---

### Fixed

- `vault-restore` (`scripts/vault-ops.sh`, auditoría externa de Codex, P1): borraba perfil e `instincts` locales antes de comprobar que podía reemplazarlos. Ahora aborta si el clon falla o no trae `profile/` e `instincts/`, aparta el original por rename a `<dir>.restore-bak.<pid>` (se conserva y se informa), crea el enlace y, si falla, devuelve el original a su sitio.
