---
version_bump: patch
section: Fixed
---

### Fixed

- Aislamiento entre proyectos y guard de rutas de credenciales: ahora resuelven el destino real (ruta relativa, componentes `..` y enlaces simbólicos) antes de decidir, deniegan entradas que no se pueden analizar, y una excepción autorizada ya no pasa si falla su registro de auditoría. Una variable `SAVIA_PAT_BLOCK` con un valor inesperado ya no apaga la protección; solo `off` lo hace. Los cambios en los hooks se entregan como parche para la orquestadora; los tests quedan en `tests/test-aislamiento-rutas-aud3.bats`.
