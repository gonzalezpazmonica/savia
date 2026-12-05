---
version_bump: patch
section: Added
---

### Added

- Lint de CI `scripts/lint-skill-shell-injection.sh`: falla si una skill (`.claude/skills/**`, con sus ficheros auxiliares) o un comando (`.claude/commands/**`) contiene la sintaxis de Claude Code que ejecuta shell al cargarse: la línea inline `!`+orden entre comillas invertidas (al inicio de línea o tras espacio) o el bloque abierto con tres comillas invertidas y `!`. Esa ejecución ocurre antes de enviar el contenido al modelo y no pasa por los hooks PreToolUse. Sintaxis verificada en la documentación oficial (code.claude.com/docs/en/slash-commands, «Inject dynamic context»). Un `!` en prosa, `KEY=!`+orden (que Claude Code no interpreta) y cualquier cosa dentro de un bloque de código normal no se marcan. Hoy no hay ninguna ocurrencia: pasa en main.
  - Enganchado a la tabla de comprobaciones de `scripts/validate-ci-local.sh`, que la CI ya ejecuta con `--fresh-only`: sin tocar workflows.
  - Tests: `tests/test-lint-skill-shell-injection.bats` (12 casos).
  - Origen: evaluación de aitmpl.com, recomendación 3 (alternativa al hook `skill-shell-guard`, que queda aparcado hasta que Savia importe skills de terceros).
