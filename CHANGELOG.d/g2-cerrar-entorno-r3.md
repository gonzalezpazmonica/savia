---
version_bump: patch
section: Security
---

### Security

- G2 deja de tener modo de prueba (HOLD #1796 r3): el agente lo activaba con `mktemp -d`, `chmod 700` y `G2_TEST_DIR`, y con `G2_PYTHON` apuntando a un validador falso la puerta devolvía PASS sin consultar a GitHub. Ahora la puerta no lee ninguna variable que cambie qué se ejecuta: `python3`, `gh` y `git` se resuelven solo en `/usr/bin` y `/usr/local/bin`, y `G2_PYTHON`, `G2_GH`, `G2_GIT` y `G2_TEST_DIR` se ignoran. Los tests copian la puerta y reescriben en su copia las rutas fijas, así que ya no llegan al `gh` real. La documentación dice ahora que el agente dentro de Claude Code también puede saltar G2 editando una copia: la autoridad real es el permiso de GitHub más el grant de la operadora, y la credencial separada de SE-488 es la solución de fondo.
