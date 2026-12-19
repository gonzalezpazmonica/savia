---
version_bump: patch
section: Fixed
---

### Fixed

- PR 1771, Codex fusion9 (P2): `path-contain-lint.sh` daba por contenida una variable si `require_contained` aparecía en cualquier parte de una línea anterior, incluso en un comentario, una cadena o un `echo`, o con el fallo descartado (`|| true`). Ahora solo cuenta una invocación real (inicio de orden, tras `;`, `&&`, `||`, `|`, `(`, `!`, `then`, `do`, `else`), sin comentarios y sin `|| true`/`|| :`. Cinco tests nuevos en `tests/test-path-contain-lib.bats`.
