---
version_bump: patch
section: Fixed
---

### Fixed

- SaviaVaults: `vault_write` y el indexador RAG ya no siguen un symlink colocado entre la comprobación de ruta y la apertura. Tras abrir se compara el inodo del descriptor con la ruta; si pasó a symlink o cambió, la escritura se rechaza (`PATH_OUTSIDE_DOME`) sin truncar y el indexador omite el fichero.
- Un error de lectura de un subdirectorio durante el recorrido del indexador ya no se interpreta como directorio vacío (que purgaba los documentos activos); aborta la sincronización y conserva el índice.
