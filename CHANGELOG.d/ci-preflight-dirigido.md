---
version_bump: minor
section: Added
---

### Added

- Gate G21 de `pr-plan`: reproduce en un worktree limpio del commit candidato las suites BATS que elige `ci-select-bats.sh` y los pasos de CI con suites explícitas que el diff toca, con el entorno y las versiones leídos del workflow (`scripts/ci-preflight-clean.sh`). Un skip donde CI exige runtime falla; versiones distintas de bats/node/bun/python avisan. Documenta el reintento de infraestructura (`gh run rerun <id> --job <job-id>` solo si no se reproduce).
