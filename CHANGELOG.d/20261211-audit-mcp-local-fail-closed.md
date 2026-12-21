---
version_bump: patch
section: Fixed
---

### Fixed

- Auditoría externa del MCP local: `mcp-security-audit.sh` ya no da `clean` con `mcpServers` de estructura inválida o JSON ilegible (hallazgo MCP-00, que además no lo descarta `--severity`); `mcp-audit.sh` sale con error (exit 2, veredicto `ERROR`) si una configuración no se parsea en vez de declarar `OK`; `audit-mcp-templates.sh` falla con cero plantillas (y el test que lo daba por bueno se corrige); `memory_save` del wrapper MCP propaga el rechazo de `memory-store.sh` al cliente (`isError`) en vez de ocultarlo.
