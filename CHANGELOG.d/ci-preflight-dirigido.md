---
version_bump: minor
section: Added
---

### Added

- Gate G21 de `pr-plan`: reproduce en un worktree limpio del commit candidato las suites BATS que elige `ci-select-bats.sh` y los pasos de CI con suites explícitas que el diff toca, con el entorno y las versiones leídos del workflow (`scripts/ci-preflight-clean.sh`). Un skip donde CI exige runtime falla; versiones distintas de bats/node/bun/python avisan. Documenta el reintento de infraestructura (`gh run rerun <id> --job <job-id>` solo si no se reproduce). «Solo docs» se decide por la salida del selector (un `.md` mapeado en `.deps.json` ejecuta su suite); el workflow se lee del commit candidato; el entorno de cada paso se pasa como array; mismo orden que CI (derivados y después el mapa de dependencias). Límite documentado: los pasos estrictos solo se activan si el diff nombra literalmente un fichero de la suite. Con G6 solapado, manda G21.
