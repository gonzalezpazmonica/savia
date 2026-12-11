---
version_bump: patch
section: Fixed
---

### Fixed

- `nidos.sh dev stop` y `nidos.sh remove` ya no señalan un PID sin validar (auditoría Codex): un `.dev-server/pid` con `0` ejecutaba `kill 0`/`kill -9 0` sobre el grupo de procesos. `dev_stop` solo acepta un PID entero mayor que 1, del mismo usuario, cuyo comando contiene el registrado en `.dev-server/command`; si no, no mata, avisa y limpia el estado.
