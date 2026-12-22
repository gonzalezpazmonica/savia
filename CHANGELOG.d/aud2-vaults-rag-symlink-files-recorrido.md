---
version_bump: patch
section: Fixed
---

### Fixed

- Cúpulas y RAG (auditoría externa): el indexador y `vault_write` ya no siguen enlaces simbólicos puestos en el último momento (no indexan ni escriben fuera de la cúpula); una nota que pasa a ser un enlace deja de servirse; con Savia Files desactivado se descartan los resultados de ficheros que seguían en el índice; y un error al recorrer la cúpula aborta el sync en vez de borrar esos documentos del índice.
