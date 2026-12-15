### Fixed

- El ejecutor de ganchos con agente (`scripts/agent-hook-runner.sh`) ahora deniega por defecto cuando el agente falta, no hay CLI o se agota el tiempo (antes permitía salvo que se configurase lo contrario). Una respuesta del agente que no sea un JSON con `allow` o `deny` exactos también se deniega, incluso con fail-open activado.
- `agent-surface-guard.sh verify` ya no da por limpia la superficie si `git` falla al leer el índice: aborta con error.
- `agent-budget-lookup.sh` gana el modo `--strict`: sin presupuesto devuelve `unknown` en vez de `0`. Sin el flag mantiene el `0` histórico, así que el hook de traza desplegado no se rompe. La marca `budget_known:false` en la traza llega solo cuando se aplica el parche del hook (`agent-trace-log.sh` pasa a llamar con `--strict`); hasta entonces la traza sigue como antes.
- El ejecutor de ganchos con agente deniega si la respuesta contiene decisiones contradictorias o un objeto roto (por ejemplo un `allow` citado del input antes del veredicto real), y limpia saltos de línea y caracteres de control del motivo para no partir el registro JSONL.
