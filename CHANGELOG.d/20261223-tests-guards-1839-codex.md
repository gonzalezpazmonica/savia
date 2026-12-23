---
version_bump: patch
section: Added
---

### Added

- Suite independiente `tests/test-guards-1839-codex.bats` (17 casos, escrita por Codex): bloqueo de credenciales en entradas de 1 KB a 1 MB, con y sin jq y python3, y aislamiento entre proyectos. Con los hooks del commit `ee8fda265` caen dos casos (PAT y data sovereignty con entrada multilínea grande); los casos de aislamiento no detectan el fallo antiguo.
