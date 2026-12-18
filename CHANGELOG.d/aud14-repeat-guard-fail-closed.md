---
version_bump: patch
section: Fixed
---

### Fixed

- El guard de repetición de herramientas (`repeat-tool-guard.sh`) falla cerrado en modo autónomo (rama `agent/*` o `SAVIA_AUTONOMOUS_RUN=1`) ante entrada vacía, ilegible, JSON inválido, herramienta sin identificar o helper ausente. El evento se decide con parseo JSON estricto, y la entrada `postToolUse` de Copilot CLI (camelCase, con `toolName` y `toolResult`, sin `hook_event_name`) se trata como evento posterior y no bloquea.
