---
version_bump: patch
section: Fixed
---

`delegation-guard.sh` y `agent-dispatch-validate.sh` fallan cerrados (exit 2) ante entrada vacía, JSON ilegible o no objeto, `tool_name` ausente o de tipo inesperado, y prompt ausente o no textual en invocaciones `Task`/`Agent`. Antes dejaban pasar esas entradas. `minimal` sigue desactivando ambos hooks. Tests cruzados de Codex en `tests/codex/test-delegacion-failclosed-codex.bats` (27 casos).
