---
version_bump: patch
section: Fixed
---

### Fixed

- Auditoría externa de guardas: el guard de ADB bloquea un nombre de comando construido por expansión del shell (`r${VACIO}m`); el gate de frontmatter de vault resuelve enlaces simbólicos antes de decidir su alcance y bloquea si falta el validador; el guard de cúpulas deja de avisar de «escritura» en un bucle que solo lee (el aviso decía algo falso). Los arreglos de `.claude/hooks/` van como parche aparte para la orquestadora.
