---
version_bump: patch
section: Security
---

### Security

- La revisora de la puerta G2 de `pre-tribunal-gates.sh` la avala GitHub, no un fichero local. G2 sigue leyendo el handle de `~/.savia/preferences.yaml`, pero solo lo acepta si `gh api repos/<owner>/<repo>/collaborators/<handle>/permission` (owner y repo del remoto `origin`) devuelve `write`, `maintain` o `admin`. Rechaza cuentas bot, la identidad declarada del agente (`SAVIA_AGENT_IDENTITY`) y la cuenta con la que `gh` empuja o el correo noreply de git, salvo que sea la operadora única del repositorio. Falla cerrado y dice qué falta: sin red, sin `gh`, sin sesión, 404, otro permiso, handle vacío o con caracteres fuera de `[A-Za-z0-9-]`. Sin caché. Escribir `preferences.yaml` ya no concede nada por sí solo. Cierra los dos P1 de Codex sobre #1796 (herramienta write de OpenCode y expansión de llaves en Bash) por diseño, sin una carrera de expresiones regulares.
- Se retira el guard Bash de escritura de `preferences.yaml` (`validate-bash-global.sh`, su port TS y `scripts/lib/prefs_write_guard.py`): con el mismo usuario del sistema no se podía cerrar cada vía. Se conservan las reglas deny de `Edit`, `Write` y `MultiEdit` sobre ese fichero. Detalle en `docs/migracion-revisora-fuera-workspace.md`.
