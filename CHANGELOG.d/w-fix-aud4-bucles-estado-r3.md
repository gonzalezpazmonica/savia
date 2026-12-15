---
version_bump: patch
section: Security
---

### Security

- loop-run-log, loop-state-init y loop-state-prune (rediseño r3 aud4): un único guard `loop_guard_write` en todos los puntos que crean, escriben o truncan estado (run-log `append` y `prune`, state-init, state-prune). Rechaza con exit 1 un symlink en la base (con o sin barra final), en `output/` y demás ancestros dentro del proyecto, en el directorio de la skill y en el fichero destino. Cierra `run-log prune`, que escribía a través de symlinks sin control. 14 tests BATS nuevos, incluido uno que verifica que el guard es idéntico en los tres scripts.
