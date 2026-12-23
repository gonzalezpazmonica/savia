---
version_bump: patch
section: Fixed
---

### Fixed

- El hook que vigila los cambios en `.gitignore` ya entiende las clases de caracteres POSIX (`[[:alpha:]]`) y los escapes dentro de una clase (`[\]]`, `[\-]`). Si no puede comprobar que la ruta de prueba casa con su patrón según git, bloquea en vez de permitir. Los tabuladores finales ya no se tratan como espacios (git solo quita espacios).
