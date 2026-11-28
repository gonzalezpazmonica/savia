---
version_bump: patch
section: Fixed
---

### Fixed

- Ya no se puede fusionar ni aprobar una PR esquivando el guion de fusiones: el guard de órdenes reconoce la fusión y la autoaprobación aunque vengan disfrazadas (llamada directa a la API de GitHub, GraphQL, `command`, `env`, rutas absolutas, comillas, `bash -c`, `eval`, subshells). Si el analizador no puede decidir, bloquea. La fusión legítima sigue yendo por `scripts/merge-sprint.sh`.
- El guard de memoria verificada encuentra la memoria de esta instalación (antes buscaba una ruta fija de otra máquina y no hacía nada), y el de origen marca como no fiable lo que llega de `gh pr view`, de búsquedas web y de herramientas MCP.
- La compuerta de estándares juzga la confidencialidad con el escáner de la rama base, igual que la CI: una PR que rebaja el escáner ya no se aprueba a sí misma.
