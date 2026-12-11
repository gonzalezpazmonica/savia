---
version_bump: patch
section: Fixed
---

### Fixed

- El motor de oleadas ya no pierde fallos dentro de un pipeline, se niega a arrancar sin `timeout`, el despachador paralelo rechaza ids que escapan de su directorio, el comprobador de profundidad falla si no puede leer los agentes, el envoltorio de presupuesto propaga fallos y plazos vencidos, y `fork-agents` cuenta como fallo que falte la CLI de Claude (salvo `FORK_AGENTS_ALLOW_NO_CLI=1`).
