---
version_bump: patch
section: Fixed
---

### Fixed

- Los controles de presupuesto de contexto ya no tratan un error como «dentro del presupuesto» (auditoría externa del 2026-12-15).
  - `scripts/context-budget-check.sh`: un porcentaje no numérico devuelve `UNKNOWN` con salida 4, en vez de `NO_ACTION` con salida 0.
  - `scripts/context-greedy-budget.py`: el presupuesto se aplica al documento ya renderizado (encabezados, metadatos y relaciones incluidos); `tokens_used` pasa a ser el tamaño real de la salida.
  - Hook `context-preflight-check.sh` (parche aparte, por vivir en `.claude/hooks/`): con `SAVIA_BUDGET_ENFORCEMENT=block`, un error del estimador, una salida que no es JSON, un agente inexistente o un veredicto desconocido bloquean la orden en lugar de dejarla pasar.
