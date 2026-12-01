---
version_bump: patch
section: Added
---

### Added

- ecosystem-watcher (SPEC-146, enmienda 2026-12-01): vigila también `anthropics/claude-plugins-official`. El informe mensual lista los commits de la ventana y una señal propia de manifiestos: licencia, permisos (hooks, `mcpServers`, `permissions`, `.mcp.json`) y telemetría. Compara `marketplace.json`, los `plugin.json` cambiados y los ficheros de hooks y licencia entre el commit anterior a la ventana y el último. Solo hace lecturas por `gh api` y no instala nada. Si no puede leer el commit anterior, `marketplace.json` o un `plugin.json` que está en el árbol, lo dice en el informe en vez de dar todo por «añadido»; el nombre de un plugin (por ejemplo `hookify`) no cuenta como clave sensible; si la API trunca cualquiera de los dos árboles, no da señales de ficheros y lo avisa; los scripts de hooks en subdirectorios (`hooks/scripts/…`, `hooks-handlers/…`) también son señal de permisos; y con más de 100 commits en la ventana el recuento se marca como mínimo («70+ más»). Nuevos `scripts/ecosystem-marketplace-watch.sh` y `scripts/ecosystem-manifest-signals.sh`.
