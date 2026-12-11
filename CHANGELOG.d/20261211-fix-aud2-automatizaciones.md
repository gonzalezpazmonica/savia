---
version_bump: patch
section: Fixed
---

Cuatro arreglos de la auditoría externa de automatizaciones: `heat-scheduler.sh` ya no ejecuta código metido en el nombre del fichero y `validate` falla cuando la entrada no es JSON válido; `run-due` sale con error si alguna tarea vencida falla; el instalador de cron escapa las rutas y aborta si `crontab` rechaza la instalación. El `--success-check` con shell queda pendiente de decisión de diseño.
