---
version_bump: patch
section: Fixed
---

### Fixed

- `.claude/hooks/task-lifecycle.sh` ya no registra un evento `created` vacío cuando la entrada no trae un `hook_event_name` real (campo ausente, vacío o `null`, o el texto citado como valor de otro campo).

### Changed

- Tests de mutantes para `.claude/hooks/task-lifecycle.sh` y `scripts/otel-emit.sh` (auditoría de #1745): un evento de tarea con espacios tras los dos puntos, indentado en varias líneas o con comillas escapadas en el asunto se sigue registrando; el hook no se cuelga con stdin abierto sin datos; un comando que solo menciona `hook_event_name` sin comillas no se registra ni arranca procesos; `CLAUDE_SESSION_ID` manda sobre `OPENCODE_SESSION_ID`, que sirve de respaldo. Informe en `docs/evidence/mutacion/pr1745-hooks-sin-forks.md`.
