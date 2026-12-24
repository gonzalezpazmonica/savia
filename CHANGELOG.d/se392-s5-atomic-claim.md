---
version_bump: patch
section: Fixed
---

### Fixed

- SE-392 S5: `session-registry.sh claim` reserva la rama de forma atómica (antes dos sesiones podían obtenerla a la vez) y los comandos que reescriben el registro ya no pierden entradas concurrentes. Un titular caducado y relevado no recupera la rama con un heartbeat.
