---
version_bump: patch
section: Fixed
---

### Fixed

- `tests/test-spec188-f4-survival.bats`: el repo sintético usaba una ruta personal fija como base por defecto y fallaba en cualquier máquina sin ese directorio (CI incluida). Ahora usa `$HOME/.cache/savia-test-tmp/survival` con `BATS_TEST_TMPDIR` como alternativa, y dos tests vigilan que no vuelva una ruta fija.
