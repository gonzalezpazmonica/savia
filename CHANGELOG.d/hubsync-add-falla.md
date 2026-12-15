---
version_bump: patch
section: Fixed
---

### Fixed

- `savia-hub-sync.sh` (subida con `--yes`) informaba «Sincronizado» y actualizaba `last_sync` aunque `git add -A` fallara (p. ej. `index.lock`), subiendo el HEAD anterior. Ahora el fallo de `git add` aborta con rc≠0 y mensaje antes de commit, envío o `last_sync`.
