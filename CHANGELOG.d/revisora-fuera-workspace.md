---
version_bump: patch
section: Security
---

### Security

- La revisora de los trabajos autónomos ya no se lee del workspace. La revisora se leía de `.claude/rules/pm-config.local.md` y del correo de la configuración git del repositorio, dos sitios que cualquier agente del workspace puede escribir. Ahora solo cuentan la variable `SAVIA_AUTONOMOUS_REVIEWER` de la persona y `~/.savia/preferences.yaml`, si es suyo, no es un enlace, está fuera del workspace y no lo puede escribir nadie más (700/600). Lo que haya en el workspace se ignora con un aviso. `savia-setup.sh autonomy` escribe ya la revisora en `~/.savia`. Cada persona configura la suya: nadie hereda la de otra. Los agentes siguen pudiendo escribir en la carpeta personal, porque corren con el mismo usuario; cerrar ese camino queda a decisión de quien administra la instalación. Cómo migrar y qué no cubre: `docs/migracion-revisora-fuera-workspace.md`.
- La puerta G2 de `pre-tribunal-gates.sh` trata `@local-user` como «sin revisora» y detiene la decisión autónoma; antes lo dejaba pasar como si fuera una persona.
- `savia-setup.sh autonomy` termina con fallo si no puede escribir la revisora (valor no válido o `preferences.yaml` convertido en enlace) y ya no escribe en el destino de un enlace. Si `~/.savia` es un enlace, ya no cambia los permisos de la carpeta a la que apunta.
- La puerta G2 de `pre-tribunal-gates.sh` ya no depende de desde qué carpeta se lance. Antes buscaba `savia-env.sh` relativo a la carpeta actual y, lanzada desde otra, se saltaba la comprobación de revisora y dejaba pasar la decisión. Ahora lo busca junto a sí misma y, si no lo encuentra, bloquea.
