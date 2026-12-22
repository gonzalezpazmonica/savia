---
version_bump: patch
section: Fixed
---

### Fixed

- Batería nocturna de BATS (incidente H2, causa C1): `nightly-full-bats.yml` no instalaba Bun y `guard-parity-check.sh` falla cerrado sin él, lo que dejaba en rojo `guard-parity-ci`, `scm-freshness-check`, `ci-extended-ratchet`, `se453-s6-codex-b` y `prompt-injection-parity`. Se añade el paso `oven-sh/setup-bun` con el mismo pin y versión (1.4.2) que `ci.yml`. Sin cambios en guards ni en tests.
