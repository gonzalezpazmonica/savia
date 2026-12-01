---
version_bump: patch
section: Added
---

### Added

- ecosystem-watcher (SPEC-146, enmienda 2026-12-01): vigila también `anthropics/claude-plugins-official`. El informe mensual lista los commits de la ventana y una señal propia de manifiestos: licencia, permisos (hooks, `mcpServers`, `permissions`, `.mcp.json`) y telemetría. Compara `marketplace.json`, los `plugin.json` cambiados y los ficheros de hooks y licencia entre el commit anterior a la ventana y el último. Solo hace lecturas por `gh api` y no instala nada. Nuevos `scripts/ecosystem-marketplace-watch.sh` y `scripts/ecosystem-manifest-signals.sh`.
