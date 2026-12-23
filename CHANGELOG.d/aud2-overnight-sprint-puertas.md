---
version_bump: patch
section: Fixed
---

### Fixed

- El bucle nocturno (`scripts/overnight-sprint-loop.sh`) ya no arranca sin el doble opt-in (variable `OVERNIGHT_SPRINT_ENABLED=true` más `--confirm-autonomous`), no lanza una tarea si el espacio de trabajo no está en una rama `agent/*`, y no la lanza si el checkpoint previo no se pudo guardar. El tope de fallos consecutivos queda fijado en 3 (el entorno solo puede bajarlo), al reanudar se restaura el contador persistido, y un estado ilegible o corrupto termina con error (código 7) en vez de «sin tareas pendientes». `--sprint-id` solo admite un componente de ruta, y el resumen de relevo nocturno ignora nombres de run con `../` (auditoría externa aud2).
