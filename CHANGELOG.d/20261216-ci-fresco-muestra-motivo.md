---
version_bump: patch
section: Fixed
---

### Fixed

- CI local: una comprobación de frescura fallida (`validate-ci-local.sh`, «Generado desfasado») conserva la primera línea de diagnóstico de su salida como motivo en la propia línea FAIL. Antes se descartaban y un error de herramienta (awk en #1819) se leía como «dato personal» (SE-487).
