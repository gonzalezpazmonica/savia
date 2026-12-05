---
version_bump: patch
section: Fixed
---

### Fixed

- PR 1771, revisión r1 (P2-1, P2-2, P2-3): `path-contain-lint.sh` ya solo da por contenida una variable si el fallo de `require_contained` corta el flujo hacia el `rm` (`|| exit`, `|| return`, `|| die`, `|| { …exit… }`, `&& … rm`, `if ! …; then …exit…`). Una llamada suelta, con `|| echo`, con `; true`, tras un `||` o una tubería, en segundo plano, en un heredoc o dentro de una cadena con `;` delante ya no cuenta. Se unen las continuaciones de línea (barra final, `&&`, `||`). Se corrige un espacio comido en el lint y se quita de la lista base la entrada del propio lint. Tests nuevos en `tests/test-path-contain-lib.bats`.
