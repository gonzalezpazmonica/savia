---
version_bump: patch
section: Fixed
---

### Fixed

- `validate-ci-local.sh` falla cerrado en dos casos que daban PASS falso (auditoría independiente de Codex):
  - `check_coherence`: salida vacía o sin ningún resultado `PASS|WARN coherence/…` de los gates ya no es PASS; es FAIL. Los tests que fijaban ese PASS pasan a esperar FAIL.
  - Estado limpio: si `git status` falla en el checkout principal o el recuento no es numérico, se emite ERROR (y en `--clean-state` un WARN visible) en vez de «Checkout principal limpio».
