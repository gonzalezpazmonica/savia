---
version_bump: patch
section: Fixed
---

### Fixed

- Cúpulas y RAG (revisión R1): un fichero ilegible (EACCES, EIO…) ya no se publica como borrado, el sync aborta y conserva el índice activo; `vault_write` no deja un fichero vacío fuera de la cúpula si un directorio intermedio es un enlace; un recorrido fallido degrada solo esa cúpula a `stale` (búsqueda) o a la alerta `walk_error` (estado) en vez de tumbar a las demás. Las notas que son enlaces, incluso a un destino dentro de la cúpula, dejan de servirse.
