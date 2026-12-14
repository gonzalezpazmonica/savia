---
version_bump: patch
section: Fixed
---

### Fixed

- `vault.sh restore` rechaza un remoto cuyo `profile/` o `instincts/` sea un symlink (o resuelva fuera del clon), antes de apartar o enlazar nada; el local queda intacto (revisión de la PR 1808)

