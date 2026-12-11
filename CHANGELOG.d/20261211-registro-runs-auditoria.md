---
version_bump: patch
section: Fixed
---

### Fixed

- Los scripts que registran las ejecuciones de agentes ya no fallan en silencio, según la auditoría externa del 2026-12-11. `agent-run-logger.sh start` sale con error y no imprime ningún identificador si no puede escribir el registro, y las actualizaciones concurrentes quedan bloqueadas para no perder entradas. `agent-run-report.sh` sale con error si el fichero falta o tiene líneas corruptas, en vez de decir «0 runs». `agent-run-log.sh` rechaza tabuladores y saltos de línea en los campos, que permitían fabricar filas. `agent-journal.sh` no escribe a través de enlaces simbólicos. Tests nuevos en `tests/test-agent-run-audit-fixes.bats`. Queda abierta la integridad del journal (anclaje externo), que necesita una decisión de diseño.
