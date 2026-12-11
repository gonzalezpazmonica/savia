---
version_bump: patch
section: Fixed
---

### Fixed

- SE-468 AC5: el detector de gates de workflow trata un registro `workflow-gates.tsv` ilegible (sin permisos) como hallazgo W0 con mensaje claro, igual que ausente o vacío, en lugar de un traceback
