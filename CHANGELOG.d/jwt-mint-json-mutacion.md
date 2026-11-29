---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/enterprise/jwt-mint.sh` firma un payload construido con `jq --arg`: un `--agent-id`, `--session-id`, `tenant_id` o elemento de `--scope` con comilla o barra ya no rompe el JSON ni añade claims propios (`exp`, `scope`). El scope firmado se reparte igual que el que comprueba la base; para valores normales el token es idéntico byte a byte
- `scripts/enterprise/jwt-mint.sh` rechaza (salida 2) un `--agent-id`, `--session-id` o `--scope` con bytes no UTF-8 antes de verificar la clave: `jq --arg` los cambiaba por U+FFFD y el token firmado no coincidía con la fila registrada. Sin `jq` sale con 5 y lo dice
- `scripts/jwt-mint.sh list --json` con la tabla vacía emite `{"ok":true,"data":[]}` en vez de JSON inválido; se retira `_json_ok`, sin uso
- Auditoría de mutación de lo que cambió #1701 en `jwt-mint.sh` (`docs/evidence/mutacion/pr1701-jwt-mint.md`)
