---
version_bump: patch
section: Fixed
---

### Fixed

- Guard de cúpulas: `git grep -O<orden>` y `git grep --open-files-in-pager=<orden>` ejecutan la orden indicada, así que ya no cuentan como lectura al mencionar `dome-grant.sh` o `dome-grants`: preguntan (y se deniegan en ejecución autónoma), igual que cualquier otra orden que pueda escribir la concesión. Antes `git grep -O"touch ~/.savia/dome-grants/g.json #" -e x` pasaba sin pregunta. Python y savia-gates, con casos nuevos en la tabla compartida. `--ext-diff` y `--textconv` dependen de la configuración de git, no de la orden, y se siguen aceptando.
