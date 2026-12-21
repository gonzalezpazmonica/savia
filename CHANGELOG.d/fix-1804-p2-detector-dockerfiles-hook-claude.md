---
version_bump: patch
section: Fixed
---

### Fixed

- Tests: el detector de Dockerfiles sin digest ya no aprueba cuando el fichero no existe o no tiene ningún `FROM`; falla con un mensaje claro.
- Tests: la regresión SE-453 S6 se ejecuta también contra el hook `.claude/hooks/data-sovereignty-gate.sh`, no solo contra el de `.opencode`.
