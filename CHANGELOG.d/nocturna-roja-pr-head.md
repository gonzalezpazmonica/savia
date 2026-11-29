---
version_bump: patch
section: Fixed
---

### Fixed

- La regla `pr-head` de `workflow-hmac-check.py` mira la estructura del workflow: en `pull_request_target` deja nombrar la cabeza solo en el env de un paso `run:` que se limita a traerla y contrastarla como datos (`git fetch`, `rev-parse`, `merge-base`, `cat-file -e|-t` y `test`; el contraste TOCTOU de `control-epoch.yml`). Cualquier otra orden en ese paso, la cabeza en el env de un paso `uses:`, el checkout de algo que no sea la base (incluido `refs/pull/N/merge` y la indirección por env) y `git archive` o un checkout partido con `\` dan FAIL. `test-se501-derived` fallaba por esto desde el 2026-11-23; la nocturna sigue en rojo por `test-se510-s2-guard-fixes` hasta que su workflow instale Bun.
