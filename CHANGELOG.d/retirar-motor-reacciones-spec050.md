---
version_bump: patch
section: Removed
---

### Removed

- SPEC-050 retirada: eliminados el motor de reacciones (scripts/reaction-engine.sh, scripts/reaction-engine-core.py), su configuración (.opencode/reaction-rules.yaml) y su prueba (tests/evals/test-reaction-engine.bats). El motor inventaba intentos fallidos atribuidos a varios modelos a partir de un simple contador y no tenía ningún consumidor activo. La spec pasa a RETIRED; el código sigue en el historial de git.
