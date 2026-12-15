---
version_bump: patch
section: Fixed
---

### Fixed

- Monitorización programada (always-on): el instalador de cron ya no ejecuta como orden lo que haya en la ruta de instalación (las rutas se entrecomillan), no borra tareas ajenas cuando falta el marcador final (aborta sin escribir), distingue «sin crontab» de un error de lectura y no declara «Installed» si `crontab` rechaza la escritura. El runner cuenta como fallo cualquier detector que salga con código distinto de cero o devuelva algo que no sea JSON, de modo que el límite de fallos consecutivos vuelve a desactivarlo. El informe con LLM solo se genera con la variable `SAVIA_DUAL_FAILOVER_ENABLED=true` y `--confirm-autonomous`; sin ambos, informe plano.
