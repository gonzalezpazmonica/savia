---
version_bump: patch
section: Fixed
---

### Fixed

- Savia Vaults ya no entrega contenido N3 o N4 a un modelo en la nube por sus herramientas MCP: una búsqueda con «*» (todas las cúpulas) deja fuera las cúpulas N3 y superiores, y leer una de ellas por nombre se rechaza, salvo que el servidor esté declarado para un modelo local (`SAVIA_VAULTS_CLIENT=local`). El guard de cúpulas de OpenCode bloquea además, antes de llamarlas, las lecturas `vault_*` sobre una cúpula N3 o superior cuando el proveedor es de nube (SE-436 §5).
