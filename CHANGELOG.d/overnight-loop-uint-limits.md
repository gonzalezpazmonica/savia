---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/overnight-sprint-loop.sh` valida `AGENT_TASK_TIMEOUT_MINUTES`, `AGENT_MAX_CONSECUTIVE_FAILURES` y `--max-tasks` como enteros decimales con tope antes de usarlos en aritmética: un valor como `HOME[$(orden)]` ya no ejecuta la orden, y `010`, `-1`, `0`, vacío o un número enorme paran el bucle con un mensaje en vez de usarse o caer al valor por defecto (review-1673 P2-2). Tests nuevos matan los supervivientes reales de la auditoría de mutación 2b (alertas medias, barrido Python y bucle nocturno).
