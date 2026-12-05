---
version_bump: patch
section: Added
---

### Added

- Lint de CI `scripts/lint-skill-shell-injection.sh`: falla si una skill (`.claude/skills/**`, con sus ficheros auxiliares) o un comando (`.claude/commands/**`) contiene la sintaxis de Claude Code que ejecuta shell al cargarse: la línea inline `!`+orden entre comillas invertidas (al inicio de línea o tras espacio) o el bloque abierto con tres comillas invertidas y `!`. Esa ejecución ocurre antes de enviar el contenido al modelo y no pasa por los hooks PreToolUse. Sintaxis verificada en la documentación oficial (code.claude.com/docs/en/slash-commands, «Inject dynamic context»). Ambas formas se detectan en todas las líneas, sin rastrear bloques de código: Claude Code las ejecuta línea a línea aunque estén dentro de un bloque normal, tras un fence sangrado o tras un fence sin cerrar (comprobado con `claude -p`; sondas en la cabecera del test). También se marca el bloque abierto con tres tildes y `!`. Un `!` suelto en prosa o en un test de shell (`[ ! -f x ]`) y `KEY=!`+orden (que Claude Code no interpreta) no se marcan. Hoy no hay ninguna ocurrencia: pasa en main.
  - Enganchado a la tabla de comprobaciones de `scripts/validate-ci-local.sh`, que la CI ya ejecuta con `--fresh-only`: sin tocar workflows.
  - Los ficheros que no son UTF-8 se analizan igual (lectura con reemplazo): Claude Code ejecuta la sintaxis aunque haya un byte latin-1 (medido), así que saltarlos era un bypass. También se reconoce el delimitador de comillas invertidas dobles.
  - Tests: `tests/test-lint-skill-shell-injection.bats` (24 casos).
  - Motivo: la ejecución al cargar no pasa por los hooks PreToolUse, así que solo se puede vigilar en CI.
