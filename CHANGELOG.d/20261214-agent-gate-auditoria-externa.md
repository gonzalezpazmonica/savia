---
version_bump: patch
section: Fixed
---

### Fixed

- Las puertas de los agentes ya no se saltan en silencio, tras la auditoría externa de Codex (6 P1 y los P2 baratos). Cada arreglo tiene su test en `tests/test-aud3-agent-gate-fixes.bats`, escrito en rojo antes.
  - `scripts/agent-gate.sh`: un `gates.json` truncado, sin comando o con política desconocida hace fallar `run` (antes daba éxito sin puertas). Los nombres, comandos y ramas entran por argv y no como código Python (un apóstrofo ya no rompe el alta). Cada puerta corre en su propio proceso, así que un `exit 0` en la primera no salta la segunda. Las altas concurrentes se bloquean y escriben de forma atómica; el `run-id` no puede ser una ruta.
  - `scripts/agent-surface-guard.sh`: un fallo de Git ya no cuenta como «nada en el índice»; un `surface.json` con listas inválidas se rechaza; los renombrados se comprueban por origen y destino (`--no-renames -z`).
  - `scripts/agent-hook-runner.sh`: con `SAVIA_AGENT_HOOK_FAIL_OPEN=false`, una respuesta vacía, sin dictamen, con decisión desconocida o con error del CLI deniega (salida 2). Evento no válido o escalar también. Una opción final sin valor ya no entra en bucle. El registro JSONL se serializa con motivo real. El CLI se mata a los 5 s si ignora TERM.
  - `scripts/agent-time-budget.sh`: con presupuesto 0 un `exit N` ya no impide emitir `BUDGET_STATUS`; plazo de gracia con KILL; fallos de puntuación o de registro se informan (`SCORE_ERROR`, `PERSIST_ERROR`) y `TOTAL_S` separa el tiempo total.
  - `scripts/agent-time-budget.sh` y `scripts/agent-gate.sh` (revisión independiente): el comando aislado corre con `bash -uo pipefail`, como antes dentro del script. Con presupuesto 0, `false | true` acaba en `crash` y una variable sin definir ya no pasa en silencio.
  - `scripts/agent-budget-lookup.sh`: el presupuesto debe ser un entero completo (`1200.5` ya no da `12005`) y el nombre no puede salir del catálogo. Nuevo `--strict` para distinguir «desconocido» de «cero»; el modo por defecto conserva el contrato antiguo (0 y salida 0).
