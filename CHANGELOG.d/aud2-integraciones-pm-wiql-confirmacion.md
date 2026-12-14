---
version_bump: patch
section: Fixed
---

### Fixed

- Los parámetros externos (equipo, iteración) ya no pueden salirse del literal WIQL: la comilla simple se duplica y los saltos de línea se rechazan (`query-lib-resolve.sh`, `pm-backend-query.py`).
- Escribir en Azure DevOps (`azdevops-queries.sh update`, `ado-bridge.sh post|patch`) exige ahora confirmar la operación concreta: el script muestra qué va a escribir y un código (`AZDEVOPS_CONFIRM=…`) que solo vale para esa operación.
- El pull del adaptador de sincronización filtra por iteración (la actual, o `--iteration`); recorrer todo requiere `--all-iterations`.
- Un fallo de red o un error HTTP de Azure ya no se presenta como «0 work items» ni como lista vacía; `pm-backend-query.py` sale con código 1 cuando hay error en modo real.
- `azure-devops-adapter.sh`: `--project`, `--backlog` o `--iteration` sin valor fallan con error (antes `--iteration` en último lugar colgaba el script).
