---
version_bump: patch
section: Fixed
---

### Fixed

- Los parámetros externos (equipo, iteración) ya no pueden salirse del literal WIQL: la comilla simple se duplica y los saltos de línea se rechazan (`query-lib-resolve.sh`, `pm-backend-query.py`).
- Escribir en Azure DevOps (`azdevops-queries.sh update`, `ado-bridge.sh post|patch`) exige ahora confirmar la operación concreta: el script muestra qué va a escribir y no ejecuta nada hasta que la persona lo apruebe con `bash scripts/ado-approve.sh <id>` desde su terminal: exige TTY y firma con una clave privada cifrada con una passphrase que solo conoce la persona (`ado-approve.sh --init` la crea); un solo uso con nonce, caduca en 15 min. La persona ve la operación y el prompt antes de firmar; una operación con saltos de línea o con caracteres de control (retorno de carro, ESC) se rechaza con un error claro, para que no falsee lo que ve la persona. El directorio de la clave pública del aprobador ya no se lee del entorno. Alcance real: sin la passphrase no se fabrica una aprobación con ficheros ni con un PTY, pero es disuasión ante un agente que sigue los guiones, no una barrera frente a un proceso hostil del mismo usuario (que podría reemplazar `~/.savia/ado-approver` o lanzar `--init` antes que la persona); por eso `--init` lo hace la persona, una vez, y custodia ese directorio.
- El pull del adaptador de sincronización filtra por iteración (la actual, o `--iteration`); recorrer todo requiere `--all-iterations`.
- Un fallo de red o un error HTTP de Azure ya no se presenta como «0 work items» ni como lista vacía; `pm-backend-query.py` sale con código 1 cuando hay error en modo real.
- `azure-devops-adapter.sh`: `--project`, `--backlog` o `--iteration` sin valor fallan con error (antes `--iteration` en último lugar colgaba el script).
