---
version_bump: patch
section: Fixed
---

### Fixed

- Savia Vaults ya no entrega contenido N3 o N4 a un modelo en la nube por sus herramientas MCP: una búsqueda con «*» (todas las cúpulas) deja siempre fuera las cúpulas N3 y superiores, también con el servidor declarado para un modelo local, y leer una de ellas por nombre se rechaza salvo que el servidor esté declarado local (`SAVIA_VAULTS_CLIENT=local`). Escribir en una cúpula N3 o superior desde la nube sigue funcionando, pero la respuesta ya no trae los avisos de la escritura (títulos de notas cercanas o duplicadas y valores en conflicto), porque citan otras notas de esa cúpula. El guard de cúpulas de Claude Code y el de OpenCode bloquean además, antes de llamarlas, las lecturas `vault_*` sobre una cúpula N3 o superior cuando el proveedor es de nube (SE-436 §5).
- Al actualizar: quien lee cúpulas N3 con un modelo local deja de verlas hasta declarar `SAVIA_VAULTS_CLIENT=local` en el entorno del servidor MCP, y en la búsqueda tiene que nombrar esas cúpulas en lugar de usar «*». En OpenCode la variable va en un fichero propio fuera del repositorio (`OPENCODE_CONFIG`), porque `opencode.json` está versionado. El README de Savia Vaults explica cómo.
