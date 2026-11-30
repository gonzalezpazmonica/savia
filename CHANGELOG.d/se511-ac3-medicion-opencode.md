---
version_bump: patch
section: Fixed
---

### Fixed

- SE-511: `context-fixed-measure.sh --entry opencode` mide los ficheros de `instructions` de `opencode.json`, que es lo que OpenCode carga, en vez de `.opencode/CLAUDE.md`. La cifra versionada de OpenCode pasa de 4.248 a 15.452 tokens por caracteres / 4. Un `opencode.json` ausente, una instrucción inexistente o un glob en la lista salen con error. Medida de AC-3 con tokens del proveedor por frontend en `docs/evidence/SE-511-AC3-medicion.md`.
