---
version_bump: patch
section: Security
---

### Security

- Los generadores automáticos de `docs/propuestas/INDEX.md` y `AGENTS.md` ya no escriben fuera del repositorio a través de enlaces (directorio, temporal o registro). Un registro rechazado ya no deja `AGENTS.md` cortado, abrir el proyecto por una ruta enlazada vuelve a registrar, y el texto del frontmatter de propuestas y agentes no puede meter HTML ni columnas en las tablas. El nombre de un fichero de propuesta tampoco: ya no añade columnas, filas, comentarios ni enlaces al índice, y los enlaces de nombres normales no cambian.
