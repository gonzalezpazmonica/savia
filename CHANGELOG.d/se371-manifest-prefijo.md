---
version_bump: patch
section: Fixed
---

### Fixed

- SE-371: el manifest del prefijo de caché vuelve a describir lo que cargan OpenCode y Claude Code (faltaban `savia-core.md` y `knowledge-discovery-priority.md`, sobraban cinco ficheros ya de lectura bajo demanda), y `cache-hygiene.sh --validate` falla si vuelve a desviarse de `opencode.json` o de los `@imports` de `CLAUDE.md`.
- SE-371: `--validate` declara por ruta exacta la única fuente mutable que sigue en el contexto fijo (el `MEMORY.md` que importa `CLAUDE.md`) y falla ante cualquier otra; antes la omitía en silencio.
- SE-371: `--validate` ve también los imports escritos en mitad de línea, en listas o con sangría, exige en el manifest las reglas de `.claude/rules/` que Claude Code carga siempre y contrasta el manifest del repo aunque se pase por ruta relativa.
- SE-371: `--validate` sigue también los imports indirectos (los de los ficheros que `CLAUDE.md` importa) y los escritos con ancla.
