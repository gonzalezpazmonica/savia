---
version_bump: patch
section: Fixed
---

### Fixed

- memory-store: `context` y `search` etiquetan el origen de cada memoria, marcan el bloque como no confiable y sanean títulos; `save` avisa por stderr (señalando `scripts/memory-index-rebuild.sh`) si falla el índice MEMORY.md; `search` marca el bloque como no confiable y rellena campos vacíos para que `origin` no se desplace (auditoría memory-store, revisión r1).
