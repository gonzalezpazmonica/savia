---
version_bump: patch
section: Fixed
---

### Fixed

- `court-findings-merge.py`: hallazgos con rutas de evidencia distintas (`path.source/control/sink`, formato de los jueces) ya no se fusionan, y un `severity` o `confidence` de tipo inválido (lista, objeto) da error estructurado y exit 3 en lugar de traceback.
