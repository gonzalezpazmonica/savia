---
version_bump: patch
section: Changed
---

### Changed

- División de la PR 1771 (rama `contencion`: contención de rutas, L13). Agrupa `scripts/lib/path-contain.sh`, el lint `path-contain-lint.sh` con su lista base (que solo puede encoger respecto a `origin/main`), la comprobación «contención de rm -rf» de `validate-ci-local.sh` y su cableado en los guiones que borran temporales (surface guard, preflight, gates-basura, pr-plan-gates, resolve-pr-conflicts, standards gate, mutantes del selector), con sus pruebas. Sustituye a los fragmentos mixtos de la PR original.
- `tests/test-standards-gate-escaner-base-mutantes.bats` copia ahora también `scripts/lib/path-contain.sh` junto al gate (9 mutantes fallaban en la PR original por no hacerlo).
