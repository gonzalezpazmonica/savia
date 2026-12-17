---
version_bump: patch
section: Fixed
---

### Fixed

- memory-store: `context` y `search` etiquetan el origen de cada memoria, marcan el bloque como no confiable y sanean títulos; `save` avisa por stderr y deja marca `.index-pending` si falla el índice MEMORY.md (auditoría memory-store).
