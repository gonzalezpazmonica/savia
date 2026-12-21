---
version_bump: patch
section: Fixed
---

### Fixed

- `project-update` (auditoría externa, P1/P2): el slug con `../` ya no sale de `projects/` (`savia_paths.py`, orquestadora); la orquestadora termina con error si falla una fase obligatoria (F2-F4); la sincronización F4 falla si se pide un radar que no existe; `portfolio-graph.sh` falla si no puede leer un directorio; el envoltorio devops falla pronto si falta el scanner.
- `project-context.sh` (P2): `status` y `detect` validan ahora el nombre del proyecto activo (guardado o por variable), igual que `set`: un nombre con `../` o un enlace que sale de `projects/` se trata como «sin proyecto activo».
