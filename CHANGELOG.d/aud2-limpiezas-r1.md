---
version_bump: patch
section: Fixed
---

### Fixed

- Limpiezas (auditoría externa, ronda r1): `loop-state-prune.sh` y `dev-session-discard.sh` rechazan `output/` (y `.claude/`) enlazados fuera del repo y confinan por ruta canónica; `memory-prune.sh` confina el tombstone/store aunque su directorio padre aún no exista (primer ancestro existente) y falla cerrado si no resuelve; `session-cleanup.sh cleanup` solo borra un `.session-pids-*.json` situado en un directorio `output/`. Tests vacuos del lote anterior rehechos para discriminar.
