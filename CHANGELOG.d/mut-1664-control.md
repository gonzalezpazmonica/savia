---
version_bump: patch
section: Changed
---

### Changed

- Tests de mutantes para `classify()` de `scripts/savia-control.py` (auditoría de #1664): las grafías que no son el ABANDONED exacto (minúsculas, subcadena, lista, espacios, sufijo, cadena vacía, 0) quedan INDETERMINATE; 3 supervivientes de la auditoría pasan a ser detectados. Sin cambio de código de producción.
