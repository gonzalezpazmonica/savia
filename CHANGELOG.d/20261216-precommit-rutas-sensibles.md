---
version_bump: patch
section: Added
---

### Added

- `scripts/check-staged-sensitive.sh` y paso 3 de `.githooks/pre-commit`: bloquean al confirmar rutas N3+ de `config/sensitive-paths.yaml` según la política de HEAD (allowlist primero, borrados permitidos, nombres con espacios, salto de línea o prefijo `-`). Con política y sin guion, o sin política al llamar al guion, falla cerrado; un repo ajeno sin política no se toca. Cubierto por `tests/codex/test-precommit-sensibles-codex.bats` (TDD cruzado).
