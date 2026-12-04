---
version_bump: patch
section: Fixed
---
- Motor del auditor de tests (`scripts/test-auditor-engine.py`): un heredoc cuyo cuerpo contiene líneas `@test` en columna 0 (un `.bats` generado desde `setup()`, como `tests/test-mutation-audit-git.bats`) ya no se descarta por «siguiente bloque»; antes el motor se comía el primer `@test` generado y contaba como reales los demás. Un heredoc sin terminador sigue sin tratarse como heredoc. Rojo en la suite nocturna: `test-auditor-engine-una-linea` y `test-se-456-test-vacuity`. Test nuevo con un setup que genera dos `@test`.
