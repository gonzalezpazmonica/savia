---
version_bump: patch
section: Fixed
---

### Fixed

- División de la PR 1771 (rama `revisora`: revisora fuera del workspace). Cierra el P1 de la revisión de Codex: la puerta G2 de `pre-tribunal-gates.sh` aceptaba cualquier `SAVIA_AUTONOMOUS_REVIEWER`, también la que un agente prefija al invocarla. Ahora G2 ignora esa variable y solo cree a `~/.savia/preferences.yaml` de la persona (propio, 600, fuera del workspace). Prueba negativa y positiva nuevas en `test-se251-pre-tribunal-gates.bats`; `docs/migracion-revisora-fuera-workspace.md` ya no describe el bypass.
