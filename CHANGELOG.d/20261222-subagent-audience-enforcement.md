---
version_bump: patch
section: Fixed
---

### Fixed

- `subagent-audience-filter.sh` sabe denegar (exit 2) `Read`, y `Grep` con contenido, hechos por un subagente sobre ficheros cuya `audience` no le incluye; si no puede validar, deniega. Hasta registrarlo en `.claude/settings.json` de forma síncrona con matcher `Read|Grep` (núcleo de gobernanza, pendiente de la operadora) no bloquea nada. `Bash`, MCP y OpenCode no quedan cubiertos.
