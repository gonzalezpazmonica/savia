### Fixed

- El ejecutor de ganchos con agente (`scripts/agent-hook-runner.sh`) ahora deniega por defecto cuando el agente falta, no hay CLI o se agota el tiempo (antes permitía salvo que se configurase lo contrario). Una respuesta del agente que no sea un JSON con `allow` o `deny` exactos también se deniega, incluso con fail-open activado.
- `agent-surface-guard.sh verify` ya no da por limpia la superficie si `git` falla al leer el índice: aborta con error.
- `agent-budget-lookup.sh` devuelve `unknown` (no `0`) cuando no hay presupuesto, y la traza de agentes lo marca con `budget_known:false` en vez de tratarlo como ilimitado.
