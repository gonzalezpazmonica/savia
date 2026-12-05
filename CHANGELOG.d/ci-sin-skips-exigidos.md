---
version_bump: patch
section: Fixed
---

### Fixed

- CI: `tests/pre-output-validator.bats` y `tests/structure/test-script-safety.bats` ya no saltan ningún test (un skip exigido cuenta como fallo): el caso `-f` de POR-007 comprueba que el validador no lo marca y que `block-force-push.sh` lo bloquea, y el escaneo de rutas `/home/<usuario>` se ejecuta también con el usuario `runner` de CI.
