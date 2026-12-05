---
version_bump: minor
section: Added
---

### Added

- Guard de subagentes de solo lectura (SE-146): un hook PreToolUse niega Write, Edit, MultiEdit, NotebookEdit y Bash con efecto de escritura a los subagentes cuyas cabeceras `tools:` declaran solo Read, Glob y Grep (jueces, p. ej. `security-judge`). La lista sale de `.claude/agents`, no se escribe a mano. Un agente con `read_only_except:` escribe solo en sus rutas de informe (CRIT-035). Falla cerrado si el tipo del subagente no se puede determinar. La sesión principal y los subagentes con permiso de escritura no cambian. Adaptado de `subagent-read-only-guard.py` de davila7/claude-code-templates (MIT). Sin gemelo en OpenCode: el motor no entrega la identidad del subagente. Doc: `docs/rules/domain/subagent-readonly-guard.md`. Hook, registro y fila de dispatch van en un parche aparte por estar bajo `.claude/`.
