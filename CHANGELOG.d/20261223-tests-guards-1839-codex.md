---
version_bump: patch
section: Added
---

### Added

- Suite independiente `tests/test-guards-1839-codex.bats` (19 casos, escrita por Codex y corregida tras revisión): bloqueo de credenciales en entradas de 1 KB a 1 MB, con y sin jq y python3, y aislamiento entre proyectos. Con los hooks del commit `ee8fda265` fallan siempre los dos casos multilínea de 1 MB en medio (PAT y data sovereignty); el de 70 KB depende de una carrera y falla casi siempre; los de aislamiento no detectan el fallo antiguo. La suite no escribe en el `output/` del repo ni consulta el daemon Shield de la máquina.
