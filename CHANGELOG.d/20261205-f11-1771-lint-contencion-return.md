---
version_bump: patch
section: Fixed
---

### Fixed

- Lint de contención, fusion11 P2-2 (PR 1771): `path-contain-lint.sh` daba por protegido un `rm -rf` cuyo guard terminaba en `|| return`, también en el nivel superior de un script ejecutado directamente, donde `return` no detiene nada y el `rm` se ejecuta. Ahora sigue el contexto (llaves de función y bucles): `return` solo corta dentro de una función, `continue`/`break` solo dentro de un bucle. Test nuevo `tests/test-path-contain-lint-corte.bats`, con una prueba que ejecuta el flujo y comprueba que el `rm` borra.
