---
version_bump: patch
section: Fixed
---

### Fixed

- SE-371: el manifest del prefijo de caché vuelve a describir lo que cargan OpenCode y Claude Code (faltaban `savia-core.md` y `knowledge-discovery-priority.md`, sobraban cinco ficheros ya de lectura bajo demanda), y `cache-hygiene.sh --validate` falla si vuelve a desviarse de `opencode.json` o de los `@imports` de `CLAUDE.md`.
