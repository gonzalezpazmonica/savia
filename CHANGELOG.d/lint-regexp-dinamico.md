---
version_bump: patch
section: Added
---

### Added

- `scripts/lint-regexp-dinamico.sh` (lección L12): lista cada `new RegExp(`/`RegExp(` cuyo primer argumento no es un literal ni pasa por `escapeRegExp`/`escapeRegex` en `.opencode/plugins/`, `scripts/opencode-plugin/` y `projects/*/src`. Lista base congelada de 29 casos de main en `tests/baselines/lint-regexp-dinamico.tsv`; un caso nuevo sale 1, una entrada que ya no casa da aviso. Test en `tests/test-lint-regexp-dinamico.bats`
