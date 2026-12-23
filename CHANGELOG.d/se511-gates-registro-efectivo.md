---
version_bump: patch
section: Fixed
---

### Fixed

- SE-511 AC-8: `context-fixed-measure.sh --gates` daba OK a un hook registrado que no podía bloquear. Ahora falla si el matcher no cubre la herramienta de la regla (columna nueva en `savia-core-gates.tsv`), si el registro es `async` o condicional (`if`), si la orden enmascara el código de salida o si `disableAllHooks` está activo.
