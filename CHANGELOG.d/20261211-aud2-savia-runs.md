---
version_bump: patch
section: Fixed
---

### Fixed

- `dev-session-discard.sh` rechaza identificadores con `..` o barras, no descarta sesiones con un proceso vivo y aborta sin tocar nada si no puede escribir el log de descartes.
- El tablero de runs (`savia-runs.sh`) ya no da por vivo un run `active` sin latido reciente (pasa a «necesita atención» con traza `stale`, umbral `SAVIA_RUNS_STALE_SECS`, 6 h), muestra `ci_failed` aunque el PR esté fusionado, marca el CI `passing` como «declarado» salvo que se aporte `--ci-evidence`, y falla con el número de línea si el ledger tiene líneas corruptas en vez de mostrarlo vacío. `savia-runs.sh show` formatea la línea `pr` completa (`#17 state=open ci=passing(declared) ...`).
