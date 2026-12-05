---
version_bump: patch
section: Fixed
---

### Fixed

- El barrido gates-basura ya no descarta en silencio las líneas de salida que no son JSON (FO4 del lint fail-open): captura json.JSONDecodeError y RecursionError, cuenta las ilegibles, avisa por stderr y una salida ilegible con rc 0 se clasifica ERROR en lugar de NEUTRO; si el clasificador muere o calla, la fila sale ERROR clasificador en vez de vacía, de modo que --compare no pierde un PERMITE
