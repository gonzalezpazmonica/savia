---
version_bump: patch
section: Fixed
---

### Fixed

- memory-store: `_update_memory_index` sustituye por espacio los caracteres de control (`\n`, `\r`, ESC, TAB) de tipo, título, topic_key y origen antes de escribir en `MEMORY.md`. Un título con salto de línea inyectaba líneas de instrucciones en el índice que se carga al arrancar (auditoría de memoria, P1).
