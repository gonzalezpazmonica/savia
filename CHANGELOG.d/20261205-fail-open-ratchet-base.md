---
version_bump: patch
section: Fixed
---

### Fixed

- `scripts/ci-extended-checks.sh` (paso 14): la lista base del lint fail-open (`scripts/lint-fail-open.baseline`) solo puede encoger respecto a la de `origin/main`; una PR ya no puede dar de alta sus propios hallazgos. Falla cerrado en CI si la rama base no se resuelve (hallazgo P2 de la revisión de la PR #1777). Tests en `tests/test-lint-fail-open.bats`.
