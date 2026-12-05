---
version_bump: patch
section: Fixed
---

### Fixed

- Lint de contención, fusion11 P2-2 (PR 1771): `path-contain-lint.sh` daba por protegido un `rm -rf` cuyo guard terminaba en `|| return`, también en el nivel superior de un script ejecutado directamente, donde `return` no detiene nada y el `rm` se ejecuta. Ahora sigue el contexto (llaves de función y bucles): `return` solo corta dentro de una función, `continue`/`break` solo dentro de un bucle. Test nuevo `tests/test-path-contain-lint-corte.bats`, con una prueba que ejecuta el flujo y comprueba que el `rm` borra.
- Lint de contención, revisión r1: la contención ya no se da por buena en todo el fichero. Un corte con `return` vale solo hasta que se cierra su función, uno con `continue`/`break` hasta que se cierra su bucle, y un `exit` dentro de una función con cuerpo `( … )` solo sale del subshell. Así, una función con `|| return 1` seguida de un `rm` fuera de ella, o la comprobación en una función y el `rm` en otra, se marcan como sin contener. Límite conocido: el lint es léxico y no sigue llamadas entre funciones ni subshells `( … )` sueltos fuera de una definición de función.
