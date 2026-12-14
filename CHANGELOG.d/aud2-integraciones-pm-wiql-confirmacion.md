## Auditoría externa de integraciones PM: WIQL, confirmación de escrituras y errores HTTP

- Los parámetros externos (equipo, iteración) ya no pueden salirse del literal WIQL: la comilla simple se duplica y los saltos de línea se rechazan (`query-lib-resolve.sh`, `pm-backend-query.py`).
- Escribir en Azure DevOps (`azdevops-queries.sh update`, `ado-bridge.sh post|patch`) exige ahora confirmar la operación concreta: el script muestra qué va a escribir y un código (`AZDEVOPS_CONFIRM=…`) que solo vale para esa operación.
- El pull del adaptador de sincronización filtra por iteración (la actual, o `--iteration`); recorrer todo requiere `--all-iterations`.
- Un fallo de red o un error HTTP de Azure ya no se presenta como «0 work items» ni como lista vacía.
