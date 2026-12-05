---
version_bump: patch
section: Fixed
---

### Fixed

- Guard de cúpulas: con un registro válido pero sin cúpulas, una orden que ejecuta o escribe `dome-grant.sh` ya no pasa sin preguntar (y se deniega en ejecución autónoma). Antes dejaba una concesión que valdría en cuanto se registrase esa cúpula. Leer el guion o correr sus tests sigue pasando.
