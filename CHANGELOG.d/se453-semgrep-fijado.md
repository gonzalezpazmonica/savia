---
version_bump: patch
section: Changed
---

### Changed

- AST Quality Gate: la capa Semgrep corre con `--metrics=off`, su versión queda fijada en `scripts/semgrep-check.sh` (la instala la persona) y `readiness-check.sh` avisa si falta o no coincide (SE-453, enmienda 2026-12-01)
