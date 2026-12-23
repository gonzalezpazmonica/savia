---
version_bump: patch
section: Fixed
---

### Fixed

- acm-enforcement: la ruta se normaliza respecto al workspace (`./`, `..`, `//`, absolutas) antes de clasificarla, sin resolver enlaces (un proyecto enlazado fuera del workspace sigue controlado); JSON malformado, JSON que no es un objeto, Glob/Grep sin `tool_input` objeto y `jq` ausente fallan cerrados (exit 2). La entrada vacía sigue siendo un no-op. acm-turn-marker: el marcador solo se crea al leer `projects/<p>/.agent-maps/INDEX.acm` existente dentro del workspace (ni subdirectorios ni INDEX anidados). Pendiente, decisión de la operadora: el identificador de turno del marcador sigue cayendo a la sesión o a `default` (nadie define `CLAUDE_TURN_ID`), así que el marcador de un turno puede valer para otro (auditoría Codex 2026-12-16).
- realpath ausente o fallido en acm-enforcement ahora falla cerrado (exit 2) en vez de permitir (revisión Codex, P2).
