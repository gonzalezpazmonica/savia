---
version_bump: patch
section: Fixed
---

### Fixed

- PR 1771, revisión r2 (P2-1, P2-2, P2-3): `path-contain-lint.sh` reconoce los heredocs con delimitador entre comillas (`<<'EOF'`, `<<"EOF"`, `<<-'EOF'`), que son la forma más habitual del repo, y deja de contar sus líneas como comprobación. Un `exit` dentro de un subshell `( … )` ya no cuenta como corte del flujo (solo el agrupador `{ … }`). Un `!` solo abre ventana de corte tras `if`, `elif`, `while` o `until`, y la ventana empieza en `then`/`do` y acaba en `fi`/`done`. Tests nuevos en `tests/test-path-contain-lib.bats`.
