---
version_bump: patch
section: Fixed
---

### Fixed

- acm-enforcement: la ruta se normaliza respecto al workspace (`./`, `..`, `//`, absolutas) antes de clasificarla, sin resolver enlaces (un proyecto enlazado fuera del workspace sigue controlado); JSON malformado, JSON que no es un objeto, Glob/Grep sin `tool_input` objeto y `jq` ausente fallan cerrados (exit 2). La entrada vacía sigue siendo un no-op. acm-turn-marker: el marcador solo se crea al leer `projects/<p>/.agent-maps/INDEX.acm` existente dentro del workspace (ni subdirectorios ni INDEX anidados).
- realpath ausente o fallido en acm-enforcement ahora falla cerrado (exit 2) en vez de permitir (revisión Codex, P2).
- acm-enforcement/acm-turn-marker: el marcador ya no cae a un `default` compartido. El ID de turno es `CLAUDE_TURN_ID`, o `session_id` + uuid del último prompt real de la persona en el transcript (lib `acm-turn-id.sh`); un turno nuevo invalida el marcador anterior. Sin identidad de sesión no se escribe marcador y la consulta amplia no se habilita (cierra el P2 de la revisión Codex).
