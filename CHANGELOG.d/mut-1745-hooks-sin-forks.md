---
version_bump: patch
section: Changed
---

### Changed

- Tests de mutantes para `.claude/hooks/task-lifecycle.sh` y `scripts/otel-emit.sh` (auditoría de #1745): un evento de tarea con espacios tras los dos puntos, indentado en varias líneas o con comillas escapadas en el asunto se sigue registrando; el hook no se cuelga con stdin abierto sin datos; un evento que solo menciona `hook_event_name` sin comillas no se registra; `CLAUDE_SESSION_ID` manda sobre `OPENCODE_SESSION_ID`. Sin cambio de código de producción; el informe `docs/evidence/mutacion/pr1745-hooks-sin-forks.md` describe un defecto menor de la guarda textual (registro `created` fantasma) cuyo arreglo va aparte.
