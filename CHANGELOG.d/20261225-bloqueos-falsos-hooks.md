---
version_bump: patch
section: Fixed
---

### Fixed

- `agent-git-discipline`: el texto entre comillas que se busca o se imprime deja de juzgarse como orden cuando nada puede ejecutarlo ni guardarlo (`scripts/lib/mask_inert_args.py`).
- Guard de cúpulas (bash y TypeScript): un directorio con muchos ficheros normales se analiza entero en lugar de darse por sospechoso; los topes siguen para enlaces, directorios y el listado total.
