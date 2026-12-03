---
version_bump: patch
section: Security
---
- **`scripts/workflow-hmac-check.py`**: el paso de datos que trae la cabeza de una PR solo queda exento si `git fetch` y `git rev-parse` usan exactamente la misma ruta `-C` (o ninguna). Antes podían apuntar a repositorios distintos y el paso comprobaba uno distinto del descargado. Hallazgo de Codex en el TDD cruzado; se añaden sus 12 pruebas y 8 propias.
