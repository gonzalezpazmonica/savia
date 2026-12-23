---
version_bump: patch
section: Fixed
---

`hook_extract_command` (`.claude/hooks/lib/hook-input.sh`) ya no devuelve 0 con comando vacío ante una llamada Bash sin `tool_input.command`, con `null` o con un valor que no es texto: sale con 2 (fallo cerrado), con y sin `jq`. Los guards que lo usan (p. ej. `block-infra-destructive.sh`) dejaban pasar esa entrada sin evaluarla. Otras herramientas no cambian. Tests independientes de Codex en `tests/structure/test-hook-input-codex.bats` (TDD cruzado).
