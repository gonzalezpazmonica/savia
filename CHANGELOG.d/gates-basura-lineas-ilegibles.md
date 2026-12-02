---
version_bump: patch
section: Fixed
---

### Fixed

- El barrido gates-basura ya no descarta en silencio las líneas de salida que no son JSON (FO4 del lint fail-open): captura solo json.JSONDecodeError, cuenta las ilegibles, avisa por stderr y una salida ilegible con rc 0 se clasifica ERROR en lugar de NEUTRO
