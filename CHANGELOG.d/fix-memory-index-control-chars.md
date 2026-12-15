---
version_bump: patch
section: Fixed
---

### Fixed

- memory-store: `_update_memory_index` sustituye por espacio los caracteres de control (`\n`, `\r`, ESC, TAB, C1 como U+0085 y U+2028/2029) de tipo, título, topic_key y origen antes de escribir en `MEMORY.md`. Un título con salto de línea inyectaba líneas de instrucciones en el índice que se carga al arrancar (auditoría de memoria, P1).
