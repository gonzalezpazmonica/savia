---
version_bump: patch
section: Security
---

### Security

- Un agente ya no puede nombrarse revisor de sus propios trabajos autónomos. La revisora se leía de `.claude/rules/pm-config.local.md` y del correo de la configuración git del repositorio, dos sitios que cualquier agente del workspace puede escribir. Ahora solo cuentan la variable `SAVIA_AUTONOMOUS_REVIEWER` de la persona y `~/.savia/preferences.yaml`, si es suyo, no es un enlace, está fuera del workspace y no lo puede escribir nadie más (700/600). Lo que haya en el workspace se ignora con un aviso. `savia-setup.sh autonomy` escribe ya la revisora en `~/.savia`. Cada persona configura la suya: nadie hereda la de otra. Cómo migrar: `docs/migracion-revisora-fuera-workspace.md`.
