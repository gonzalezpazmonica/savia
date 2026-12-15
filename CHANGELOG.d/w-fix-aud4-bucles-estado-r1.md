---
version_bump: patch
section: Security
---

### Security

- loop-run-log (revisión r1 aud4): con la base por defecto rechaza `output/` y `output/loop-run-log` si son symlink, y rechaza también un `LOOP_RUN_LOG_DIR` que sea symlink, igual que ya hacían state-init y state-prune. Los tests de estado usan una raíz falsa en vez de escribir en el `output/` del checkout. 5 tests BATS nuevos.
