---
version_bump: patch
section: Added
---

### Added

- Barrido L10 (regla 2): `scripts/gates-basura-sweep.sh` y `tests/test-gates-basura-bloquea.bats` ejecutan cada gate PreToolUse de settings con cuatro entradas basura (JSON inválido, `{}`, tipos erróneos y stdin vacío) y fallan ante un «permitido» explícito fuera de la lista base `tests/baselines/gates-basura-permite.tsv` (hoy vacía). El test comprueba además que se ejecutan tantos hooks como entradas .sh/.py hay en settings. Informe en `docs/evidence/barridos/20261129-gates-basura.md`.
