---
version_bump: patch
section: Security
---

### Security

- SE-443 S2: `/mcp-recommend` ejecuta `mcp-security-audit.sh --osv` antes de dar por buena la instalación de un MCP `npx`/`uvx` (1 no habilita; 2 pide confirmación), con `Bash` limitado a esa orden. Su catálogo deja de proponer paquetes sin versión y usa para Context7 el paquete fijado en la plantilla del repo.
