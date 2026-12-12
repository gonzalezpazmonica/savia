---
version_bump: patch
section: Fixed
---

### Fixed

- Limpiezas (auditoría externa, ronda r2): `memory-prune.sh` rechaza cualquier componente `..` en `--store` y `--tombstone` antes de confinar; `dev-session-discard.sh` rechaza `discard-log.jsonl` y `state.json.discarded` si son symlinks; `session-cleanup.sh cleanup` solo borra el fichero de pids si su directorio físico es `<PROJECT_ROOT>/output` (por defecto, el cwd).
