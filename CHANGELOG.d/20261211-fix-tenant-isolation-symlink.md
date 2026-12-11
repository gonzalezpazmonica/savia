---
version_bump: patch
section: Fixed
---

### Fixed

- `tenant-isolation-gate.sh` (auditoría externa de Codex, RBAC y multi-inquilino, P1): el gate decidía por el texto de la ruta, así que un enlace simbólico dentro de un tenant que apuntara a otro tenant (`tenants/alpha/link -> ../beta`) o fuera de `tenants/` se leía y escribía sin bloqueo. Ahora resuelve la ruta (se siguen los enlaces del tramo existente, valen también los ficheros nuevos) y autoriza por la ubicación real: un destino en otro tenant, o una ruta que cae en el tenant activo pero sale de él por un enlace, se bloquea con exit 2.
- `tenant-isolation-gate.sh` (P2): con el módulo y un tenant activos, entrada vacía, JSON roto, JSON sin ruta, `jq` o `python3` ausentes y resolución fallida bloquean (exit 2) en vez de dejar pasar. Sin módulo o sin tenant activo no cambia nada.
- `tenant-isolation-gate.sh` (P2): la lista de directorios del núcleo (`docs/`, `scripts/`, `tests/`, `output/`, `.claude/`) ya no deja cruzar de tenant (`tenants/beta/docs/x` con tenant `alpha` se permitía); se comprueba el tenant antes y la lista solo vale fuera de `tenants/`.
- `tenant-isolation-gate.sh` (revisión independiente, P1): un tenant guardado fuera del workspace (`tenants/beta` o todo `tenants/` como enlace a otro disco) volvía a leerse desde otro tenant porque la ruta resuelta ya no contenía `/tenants/`. Ahora se bloquea si la ruta escrita o la resuelta pertenece a otro tenant, y la raíz del tenant activo se calcula con `realpath`. Un enlace dentro del tenant activo que sale hacia fuera del workspace también se bloquea; un tenant activo que vive en otro disco sigue funcionando.
- `tenant-isolation-gate.sh` (revisión independiente, P1): una ruta con saltos de línea (`tenants/beta/x\n0\n\n1`) falsificaba la salida del resolvedor y dejaba pasar el acceso a otro tenant, con la auditoría anotada como propio. Ahora una ruta con caracteres de control se bloquea (exit 2). Además `tenants/alpha/enlace/../secreto` ya no se simplifica por texto antes de seguir el enlace: se autoriza por donde cae de verdad.
