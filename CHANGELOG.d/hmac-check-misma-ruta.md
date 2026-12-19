---
version_bump: patch
section: Security
---
- **`scripts/workflow-hmac-check.py`**: el paso de datos que trae la cabeza de una PR solo queda exento si `git fetch` y `git rev-parse` usan exactamente la misma ruta `-C` (o ninguna). Antes podían apuntar a repositorios distintos y el paso comprobaba uno distinto del descargado. Hallazgo de Codex en el TDD cruzado; se añaden sus 12 pruebas (una invertida para afirmar el contrato nuevo, con su autoría intacta), 8 propias y un caso bats en `tests/test-se501-derived.bats` que ejecuta ambas suites. Ese bats corre en local y en la suite completa nocturna (`nightly-full-bats.yml`); no corre en la CI de cada PR.
